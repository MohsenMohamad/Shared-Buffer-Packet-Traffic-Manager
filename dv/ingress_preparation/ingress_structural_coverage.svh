    // These conditional checks intentionally seed locally consistent storage
    // instead of claiming that live input could reach the starting depth.
    typedef struct packed {
        int lane_index, descriptor, slot, size;
        bit partial_word;
        logic [511:0] bytes;
    } sealed_word_t;

    task automatic seed_storage(ingress_live_fixture fixture, ingress_oracle reference,
                                sealed_word_t seed);
        fixture_frame producer;
        frame_state expected;
        buffered_word_t buffer;
        staged_t staged_word;
        ingress_metadata_t header;
        disposition_t result_record;
        int p, descriptor;
        p = seed.lane_index;
        descriptor = seed.descriptor;
        header = '{16'(seed.size), 8'(p), 8'd0, 16'(100 + descriptor), 2'd0};
        result_record = '{1'b0, COMMITTED, header.length, header.destination,
                          header.traffic_class, header.tag_value};

        producer = new;
        producer.port = p;
        producer.qid = p * CLASS_COUNT;
        producer.cells = 1;
        producer.status_slot = seed.slot;
        producer.header = header;
        producer.bytes_in = seed.partial_word ? 8 : seed.size;
        fixture.frames[descriptor] = producer;
        fixture.available.free_desc--;
        fixture.available.reserved_free++;
        fixture.available.unreserved--;
        fixture.available.held[producer.qid]++;
        fixture.stream[p].dispositions[seed.slot] = result_record;
        if (seed.partial_word) begin
            fixture.stream[p].assembling = descriptor;
            fixture.stream[p].fill_bytes = 8;
            fixture.stream[p].assembling_word = seed.bytes;
        end else begin
            buffer = '{descriptor, 0, 1, seed.bytes};
            fixture.stream[p].words.push_back(buffer);
        end

        expected = new;
        expected.identity = '{0, 64'(seed.slot), p};
        expected.header = header;
        expected.qid = p * CLASS_COUNT;
        expected.demand = 1;
        expected.status_slot = seed.slot;
        expected.consumed = seed.partial_word ? 8 : seed.size;
        reference.owner[descriptor] = expected;
        reference.lane[p].status[seed.slot] = '{result_record, expected.identity, 0};
        if (seed.partial_word) begin
            reference.lane[p].assembly = descriptor;
            reference.lane[p].partial_bytes = 8;
            reference.lane[p].partial_data = seed.bytes;
        end else begin
            staged_word = '{descriptor, 0, seed.size, seed.bytes, 1};
            reference.lane[p].staged.push_back(staged_word);
        end
    endtask

    task automatic seed_old_capture(ingress_live_fixture fixture, ingress_oracle reference,
                                    ingress_t beat, int sequence_index);
        capture_t old_head;
        old_head = '{beat, '{0, 64'(sequence_index), 0}};
        fixture.stream[0].capture_fifo.push_back(beat);
        fixture.stream[0].source_mid_frame = !beat.beat.last;
        reference.lane[0].captures.push_back(old_head);
        reference.lane[0].capture_continuation = !beat.beat.last;
        reference.lane[0].next_sequence = 64'(sequence_index + 1);
    endtask

    task automatic seed_ring_shape(ingress_live_fixture fixture, ingress_oracle reference,
                                   int p, int head, int count);
        fixture.stream[p].status_head = head;
        fixture.stream[p].status_tail = (head + count) % RX_DISPOSITION_DEPTH;
        fixture.stream[p].status_count = count;
        reference.lane[p].status_head = head;
        reference.lane[p].status_tail = (head + count) % RX_DISPOSITION_DEPTH;
        reference.lane[p].status_count = count;
    endtask

    task automatic run_sealed_capacity(int alternative, bit status_ring, string fault);
        ingress_live_fixture fixture;
        ingress_oracle reference;
        ingress_t beat;
        ingress_t [PORTS-1:0] offered;
        edge_t sample, reset_sample;
        policy_t policy;
        disposition_t reject_record;
        string alarm, expected, family_id;
        bit triggered;

        fixture = new(profile);
        reference = new(profile);
        fixture.initialized = 1;
        fixture.running = 1;
        fixture.available.unreserved = fixture.cells;
        fixture.available.physical_free = fixture.cells;
        fixture.available.free_desc = fixture.descriptors;
        reference.initialized = 1;
        reference.running = 1;
        for (int q = 0; q < width_ports * CLASS_COUNT; q++) begin
            policy.limit[q] = 11'(fixture.cells);
            policy.threshold[q] = 1;
        end

        beat.valid = 1;
        beat.metadata = '{16'd60, 8'd0, 8'd0, 16'h5a5a, 2'd0};
        beat.beat = '{64'h8877665544332211, 8'hff, 1'b0};
        if (status_ring) begin
            seed_ring_shape(fixture, reference, 0, 7, 8);
            for (int i = 0; i < RX_DISPOSITION_DEPTH; i++) begin
                int slot;
                slot = (7 + i) % RX_DISPOSITION_DEPTH;
                reject_record = '{1'b1, BAD_ROUTE, 16'd60, 8'd255, 8'd0, 16'(i)};
                fixture.stream[0].dispositions[slot] = reject_record;
                reference.lane[0].status[slot] = '{reject_record, '{0, 64'(i), 0}, 1};
            end
            if (alternative == 1)
                seed_storage(fixture, reference, '{0, 0, 7, 60, 0, 512'h1234});
            beat.metadata.destination = 8'd255;
            beat.beat.last = 1;
            seed_old_capture(fixture, reference, beat, 8);
            family_id = alternative == 0 ? "status_full_exchange" : "status_full_hold";
        end else begin
            seed_ring_shape(fixture, reference, 0, 0, 4);
            for (int i = 0; i < 4; i++)
                seed_storage(fixture, reference,
                             '{0, i, i, 60, alternative == 2 && i == 3, 512'(i + 1)});
            case (alternative)
                0: fixture.allow_full_stage_exchange = 1;
                3: begin
                    beat.metadata.destination = 8'd255;
                    beat.beat.last = 1;
                end
                4: begin
                    beat.beat.keep = 0;
                    beat.beat.last = 1;
                end
                5: begin
                    fixture.stream[0].draining = 1;
                    reference.lane[0].draining = 1;
                    beat.beat.last = 1;
                end
                6: begin
                    fixture.allow_full_stage_exchange = 1;
                    fixture.write_start = 1;
                    reference.write_cursor = 1;
                    seed_ring_shape(fixture, reference, 1, 0, 1);
                    seed_storage(fixture, reference, '{1, 4, 0, 60, 0, 512'h4321});
                end
                default: begin end
            endcase
            seed_old_capture(fixture, reference, beat, alternative == 2 ? 3 : 4);
            family_id = key("structural_stage", alternative);
        end

        sample = fixture.advance(1, 0, 1, policy, offered, '0);
        if (status_ring) begin
            triggered = sample.old.status_depth[0] == 8 &&
                (alternative == 0 ? sample.status_pop[0] && sample.status_insert[0] :
                 !sample.status_pop[0] && !sample.status_insert[0] && !sample.pop[0]);
        end else begin
            triggered = sample.old.stage_depth[0] == 4 && sample.write_accept;
            case (alternative)
                0: triggered &= sample.write_grant.ingress_port == 0 && sample.pop[0] &&
                                sample.assembly_write[0] && sample.reserve[0].present;
                1: triggered &= sample.write_grant.ingress_port == 0 && !sample.pop[0];
                2: triggered &= sample.write_grant.ingress_port == 0 && sample.assembly_write[0] &&
                                !sample.first[0] && !sample.reserve[0].present;
                3: triggered &= sample.discard[0] && sample.first[0] &&
                                sample.decision[0].reason == BAD_ROUTE && !sample.reserve[0].present;
                4: triggered &= sample.discard[0] && sample.first[0] && sample.abort_mark[0].present;
                5: triggered &= sample.discard[0] && !sample.first[0] && !sample.status_insert[0];
                6: triggered &= sample.write_grant.ingress_port == 1 && !sample.pop[0];
                default: triggered = 0;
            endcase
        end
        if (!triggered) begin
            $display("TM18_STRUCTURAL_UNTRIGGERED old=%0d grant=%b accept=%b writer=%0d pop=%b assembly=%b reserve=%b reason=%0d",
                     sample.old.stage_depth[0], sample.write_grant.present, sample.write_accept,
                     sample.write_grant.ingress_port, sample.pop[0], sample.assembly_write[0],
                     sample.reserve[0].present, sample.decision[0].reason);
            $display("TM18_STRUCTURAL_UNTRIGGERED_TRACE %h", sample);
            $fatal(1, "Structural case %s has no active precondition", family_id);
        end

        case (fault)
            "phantom_exchange": begin
                sample.pop[0] = 1;
                sample.popped[0] = beat;
                expected = "SERVICE";
            end
            "missing_partial_service": begin
                sample.pop[0] = 0;
                expected = "SERVICE";
            end
            "premature_status_insert": begin
                sample.status_insert[0] = 1;
                expected = "STATUS_INSERT";
            end
            "phantom_completion": begin
                sample.status_ready_write[0][0] = 1;
                expected = "STATUS_COMPLETE";
            end
            "": expected = "";
            default: $fatal(1, "Unknown sealed capacity fault %s", fault);
        endcase
        alarm = reference.observe(sample);
        if (alarm != expected || sample.pre_edge != 0)
            $fatal(1, "Structural %s fault=%s expected=%s observed=%s at %0d",
                   family_id, fault, expected, alarm, sample.pre_edge);
        $display("TM18_STRUCTURAL_TRACE profile=%0d id=%s fault=%s detector=%s %h",
                 profile, family_id, fault, alarm, sample);
        if (fault == "") begin
            reset_sample = fixture.advance(0, 1, 0, policy, offered, '0);
            alarm = reference.observe(reset_sample);
            if (alarm != "" || reference.finish() != "" || reference.canceled_statuses == 0)
                $fatal(1, "Structural %s did not cancel its seeded state", family_id);
            gate.observe(0, CAP, family_id);
        end
    endtask

    task automatic qualify_sealed_capacity();
        for (int i = 0; i < 7; i++)
            run_sealed_capacity(i, 0, "");
        run_sealed_capacity(0, 1, "");
        run_sealed_capacity(1, 1, "");
        run_sealed_capacity(6, 0, "phantom_exchange");
        run_sealed_capacity(2, 0, "missing_partial_service");
        run_sealed_capacity(1, 1, "premature_status_insert");
        run_sealed_capacity(0, 1, "phantom_completion");
        $display("TM18_SEALED_CAPACITY_PASS profile=%0d positives=9 negatives=4", profile);
    endtask
