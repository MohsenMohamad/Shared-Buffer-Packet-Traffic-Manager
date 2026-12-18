package ingress_fixture_pkg;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;

    // Literal component transactions from the hand tables. This producer has
    // no reference-model handle and does not call any oracle function.
    class ingress_hand_fixture;
        int unsigned ports, cells, descriptors;
        int unsigned number;
        state_t prior;
        policy_t policy;
        bit [DESCS-1:0] occupied;
        bit cleanup_case, defer_cleanup, isolated_cleanup;
        logic [7:0] byte_salt;
        int competitor_capture;

        function new(int profile, bit cleanup_case = 0, bit defer_cleanup = 0,
                     bit isolated_cleanup = 0, input int competitor_capture = 0);
            prior = '0;
            policy = '0;
            number = 0;
            ports = profile == SMALL ? 2 : 4;
            cells = profile == SMALL ? 16 : 1024;
            descriptors = profile == SMALL ? 8 : 256;
            for (int q = 0; q < ports * CLASS_COUNT; q++) begin
                policy.limit[q] = 11'(cells);
                policy.threshold[q] = 11'd1;
            end
            this.cleanup_case = cleanup_case;
            this.defer_cleanup = defer_cleanup;
            this.isolated_cleanup = isolated_cleanup;
            byte_salt = 0;
            this.competitor_capture = competitor_capture;
        endfunction

        function ingress_t payload(int unsigned beat_number);
            ingress_t item;
            item = '0;
            item.valid = 1;
            item.metadata = '{16'd65, 8'd0, 8'd0, 16'd7, 2'b01};
            if (beat_number != 0)
                item.metadata = '1;
            for (int b = 0; b < 8; b++)
                item.beat.data[b*8 +: 8] = 8'(8 * beat_number + b) ^ byte_salt;
            item.beat.keep = beat_number == 8 ? 8'h01 : 8'hff;
            item.beat.last = beat_number == 8;
            return item;
        endfunction

        function ingress_t bad_route();
            ingress_t header;
            header = '0;
            header.valid = 1;
            header.metadata = '{16'd0, 8'd255, 8'd0, 16'd7, 2'b11};
            header.beat.last = 1;
            return header;
        endfunction

        function publication_t publication();
            return '{1, 1, 3, 0, 5, 2, 16'd65, 16'd7, 2'b01, 0};
        endfunction

        function void old_free_ranks(ref edge_t item, input bit choose_three);
            int rank;
            bit [DESCS-1:0] taken;
            rank = 0;
            taken = occupied;
            if (choose_three && !occupied[3]) begin
                item.rank_valid[0] = 1;
                item.rank_id[0] = 8'd3;
                taken[3] = 1;
                rank = 1;
            end
            for (int id = 0; id < descriptors && rank < ports; id++) begin
                if (!taken[id]) begin
                    item.rank_valid[rank] = 1;
                    item.rank_id[rank] = 8'(id);
                    rank++;
                end
            end
        endfunction

        function void write_at(ref edge_t item, input int index, input int addr);
            item.write_grant = '{1, 1, 3, index, (index == 1), 0};
            item.write_offer = 1;
            item.write_accept = 1;
            item.staged_remove = 1;
            item.write_id = addr;
            item.ram_write.present = 1;
            item.ram_write.address = addr;
            for (int b = 0; b < 64; b++)
                item.ram_write.data[b*8 +: 8] = (index == 0 ? 8'(b) : 8'd64) ^ byte_salt;
            item.committed_write = item.ram_write;
            item.settled.pool.physical_free--;
            item.settled.pool.reserved_free--;
        endfunction

        function void rotated_batch(ref edge_t item);
            if (number inside {[5:13]}) begin
                item.offered[1] = payload(number - 5);
                item.capture[1] = 1;
                item.settled.capture_depth[1] = 1;
            end
            if (number inside {[6:14]}) begin
                item.popped[1] = payload(number - 6);
                item.pop[1] = 1;
                item.assembly_write[1] = 1;
            end
            case (number)
                5: begin
                    item.offered[0] = bad_route();
                    item.capture[0] = 1;
                    item.settled.capture_depth[0] = 1;
                end
                6: begin
                    item.popped[0] = bad_route();
                    item.pop[0] = 1;
                    item.first[0] = 1;
                    item.first[1] = 1;
                    item.discard[0] = 1;
                    item.status_insert[0] = 1;
                    item.status_insert[1] = 1;
                    item.decision[0] = '{1, 0, item.popped[0].metadata, 0, 0, 0, 2'd1, BAD_ROUTE};
                    item.decision[1] = '{1, 1, item.popped[1].metadata, 1, 0, 2, 2'd0, COMMITTED};
                    item.reserve[1] = '{1, 0, 2, 3};
                    item.installed_owner[1] = item.reserve[1];
                    item.settled.admit_cursor = 1;
                    item.settled.capture_depth[0] = 0;
                    item.settled.assembling[1] = 1;
                    item.settled.stage_depth[1] = 1;
                    item.settled.status_depth[0] = 1;
                    item.settled.status_depth[1] = 1;
                    item.settled.status_tail[0] = 1;
                    item.settled.status_tail[1] = 1;
                    item.settled.pool.unreserved = cells - 2;
                    item.settled.pool.reserved_free = 2;
                    item.settled.pool.free_desc = descriptors - 1;
                    item.settled.pool.held[0] = 2;
                    occupied[3] = 1;
                end
                7: begin
                    item.pulse[0] = '{1, BAD_ROUTE, 16'd0, 8'd255, 8'd0, 16'd7};
                    item.status_pop[0] = 1;
                    item.settled.status_depth[0] = 0;
                    item.settled.status_head[0] = 1;
                end
                13: item.assembly_close[1] = 1;
                14: begin
                    item.settled.capture_depth[1] = 0;
                    item.settled.assembling[1] = 0;
                    item.assembly_close[1] = 1;
                    write_at(item, 0, 5);
                    item.settled.write_cursor = 2 % ports;
                end
                15: begin
                    write_at(item, 1, 2);
                    item.committed_append = '{1, 5, 2};
                    item.link_append = item.committed_append;
                    item.final_record = publication();
                    item.settled.stage_depth[1] = 0;
                    item.settled.publication_pending = 1;
                end
                16: begin
                    item.publication = publication();
                    item.publication.mark = 1;
                    item.queue_append = item.publication;
                    item.status_ready_write[1][0] = 1;
                    item.settled.publication_pending = 0;
                end
                17: begin
                    item.pulse[1] = '{1, COMMITTED, 16'd65, 8'd0, 8'd0, 16'd7};
                    item.status_pop[1] = 1;
                    item.settled.status_depth[1] = 0;
                    item.settled.status_head[1] = 1;
                end
                18: begin
                    item.pool_return[0] = '{1, 1, 0, 5, 3, 0, 0};
                    item.settled.pool.physical_free = cells - 1;
                    item.settled.pool.unreserved = cells - 1;
                    item.settled.pool.held[0] = 1;
                end
                19: begin
                    item.pool_return[0] = '{1, 1, 1, 2, 3, 0, 0};
                    item.settled.pool.physical_free = cells;
                    item.settled.pool.unreserved = cells;
                    item.settled.pool.held[0] = 0;
                    item.settled.pool.free_desc = descriptors;
                    occupied[3] = 0;
                end
                default: begin end
            endcase
        endfunction

        function void zero_cleanup(ref edge_t item);
            ingress_t malformed, last;
            int unsigned contenders, complete_at;
            contenders = (ports == 4 && !isolated_cleanup) ? 4 : 1;
            malformed = '0;
            malformed.valid = 1;
            malformed.metadata = '{16'd60, 8'd0, 8'd0, 16'h55, 2'b00};
            last = malformed;
            last.beat.last = 1;
            if (number == 5) begin
                for (int i = 0; i < contenders; i++) begin
                    item.offered[i] = malformed;
                    item.capture[i] = 1;
                    item.settled.capture_depth[i] = 1;
                end
            end
            if (number == 6) begin
                item.settled.admit_cursor = 1;
                item.settled.pool.unreserved = cells - contenders;
                item.settled.pool.reserved_free = contenders;
                item.settled.pool.free_desc = descriptors - contenders;
                item.settled.pool.held[0] = 11'(contenders);
                for (int i = 0; i < contenders; i++) begin
                    item.popped[i] = malformed;
                    item.pop[i] = 1;
                    item.first[i] = 1;
                    item.discard[i] = 1;
                    item.status_insert[i] = 1;
                    item.decision[i] = '{1, i, malformed.metadata, 1, 0, 1, 2'd0, COMMITTED};
                    item.reserve[i] = '{1, 0, 1, i};
                    item.installed_owner[i] = item.reserve[i];
                    item.abort_mark[i] = '{1, i, 0, 1, 0, 0};
                    item.invalidate[i] = 1;
                    item.settled.capture_depth[i] = 0;
                    item.settled.status_depth[i] = 1;
                    item.settled.status_tail[i] = 1;
                    item.settled.draining[i] = 1;
                    item.settled.cleanup_pending[i] = 1;
                    occupied[i] = 1;
                end
            end
            if (isolated_cleanup && competitor_capture == 0 && ports == 4 && number == 7) begin
                for (int i = 1; i < ports; i++) begin
                    item.offered[i] = bad_route();
                    item.capture[i] = 1;
                    item.settled.capture_depth[i] = 1;
                end
            end
            if (isolated_cleanup && competitor_capture == 0 && ports == 4 && number == 8) begin
                for (int i = 1; i < ports; i++) begin
                    item.popped[i] = bad_route();
                    item.pop[i] = 1;
                    item.first[i] = 1;
                    item.discard[i] = 1;
                    item.status_insert[i] = 1;
                    item.decision[i-1] = '{1, i, item.popped[i].metadata, 0, 0, 0, 2'd1, BAD_ROUTE};
                    item.settled.capture_depth[i] = 0;
                    item.settled.status_depth[i] = 1;
                    item.settled.status_tail[i] = 1;
                end
                item.settled.admit_cursor = 2;
            end
            if (isolated_cleanup && competitor_capture == 0 && ports == 4 && number == 9) begin
                for (int i = 1; i < ports; i++) begin
                    item.pulse[i] = '{1, BAD_ROUTE, 16'd0, 8'd255, 8'd0, 16'd7};
                    item.status_pop[i] = 1;
                    item.settled.status_depth[i] = 0;
                    item.settled.status_head[i] = 1;
                end
            end
            if (defer_cleanup && number == 7) begin
                item.cleanup_grant = 1;
                item.settled.cleanup_cursor = 1;
            end
            for (int i = 0; i < contenders; i++) begin
                complete_at = 7 + i + int'(defer_cleanup) + int'(competitor_capture == 6);
                if (number == complete_at) begin
                    item.cleanup_grant = 1;
                    item.cleanup_ingress = i;
                    item.cleanup = '{1, 0, 1, 0, i, 0, 1};
                    item.pool_return[ports] = item.cleanup;
                    item.status_ready_write[i][0] = 1;
                    item.settled.cleanup_pending[i] = 0;
                    item.settled.cleanup_cursor = (i + 1) % ports;
                    item.settled.pool.unreserved++;
                    item.settled.pool.reserved_free--;
                    item.settled.pool.free_desc++;
                    item.settled.pool.held[0]--;
                    occupied[i] = 0;
                end
                if (number == complete_at + 1) begin
                    item.status_pop[i] = 1;
                    item.pulse[i] = '{1, FRAME_ERROR, 16'd60, 8'd0, 8'd0, 16'h55};
                    item.settled.status_head[i] = 1;
                    item.settled.status_depth[i] = 0;
                end
                if (number == 12) begin
                    item.offered[i] = last;
                    item.capture[i] = 1;
                    item.settled.capture_depth[i] = 1;
                end
                if (number == 13) begin
                    item.pop[i] = 1;
                    item.popped[i] = last;
                    item.discard[i] = 1;
                    item.settled.draining[i] = 0;
                    item.settled.capture_depth[i] = 0;
                end
            end
        endfunction

        function void arriving_abort(ref edge_t item);
            ingress_t header;
            int unsigned compete, d;
            if (competitor_capture == 0)
                return;
            header = '0;
            header.valid = 1;
            header.metadata = '{16'd60, 8'd0, 8'd0, 16'h55, 2'b00};
            compete = 32'(competitor_capture + 2);
            d = 1;
            if (number == competitor_capture) begin
                item.offered[1] = header;
                item.capture[1] = 1;
                item.settled.capture_depth[1] = 1;
            end
            if (number == competitor_capture + 1) begin
                item.pop[1] = 1;
                item.popped[1] = header;
                item.first[1] = 1;
                item.discard[1] = 1;
                item.status_insert[1] = 1;
                item.decision[0] = '{1, 1, header.metadata, 1, 0, 1, 2'd0, COMMITTED};
                item.reserve[0] = '{1, 0, 1, d};
                item.installed_owner[1] = item.reserve[0];
                item.abort_mark[1] = '{1, d, 0, 1, 0, 0};
                item.invalidate[1] = 1;
                item.settled.capture_depth[1] = 0;
                item.settled.status_depth[1] = 1;
                item.settled.status_tail[1] = 1;
                item.settled.draining[1] = 1;
                item.settled.cleanup_pending[1] = 1;
                item.settled.admit_cursor = 2;
                item.settled.pool.unreserved--;
                item.settled.pool.reserved_free++;
                item.settled.pool.free_desc--;
                item.settled.pool.held[0]++;
                occupied[d] = 1;
            end
            if (number == compete) begin
                item.cleanup_grant = 1;
                item.cleanup_ingress = 1;
                item.cleanup = '{1, 0, 1, 0, d, 0, 1};
                item.pool_return[ports] = item.cleanup;
                item.settled.cleanup_cursor = 2;
                item.settled.cleanup_pending[1] = 0;
                item.status_ready_write[1][0] = 1;
                item.settled.pool.unreserved++;
                item.settled.pool.reserved_free--;
                item.settled.pool.free_desc++;
                item.settled.pool.held[0]--;
                occupied[d] = 0;
            end
            if (number == compete + 1) begin
                item.status_pop[1] = 1;
                item.pulse[1] = '{1, FRAME_ERROR, 16'd60, 8'd0, 8'd0, 16'h55};
                item.settled.status_head[1] = 1;
                item.settled.status_depth[1] = 0;
            end
            header.beat.last = 1;
            if (number == 12) begin
                item.offered[1] = header;
                item.capture[1] = 1;
                item.settled.capture_depth[1] = 1;
            end
            if (number == 13) begin
                item.popped[1] = header;
                item.pop[1] = 1;
                item.discard[1] = 1;
                item.settled.capture_depth[1] = 0;
                item.settled.draining[1] = 0;
            end
        endfunction

        function edge_t next_edge();
            edge_t item;
            item = '0;
            item.pre_edge = longint'(number);
            item.settled_edge = item.pre_edge;
            item.reset_assertion = number == 0;
            item.rst_n = number >= 3;
            item.run_enable = number >= 4 || number == 0;
            item.old = prior;
            item.settled = prior;
            if (number == 3) begin
                item.settled.initialized = 1;
                item.settled.pool.physical_free = cells;
                item.settled.pool.unreserved = cells;
                item.settled.pool.free_desc = descriptors;
            end
            if (number == 4) begin
                item.settled.running = 1;
                if (!cleanup_case) begin
                    policy.ecn_enable[0] = 1;
                    policy.threshold[0] = 2;
                end
            end
            item.policy = policy;
            if (number >= 5) begin
                for (int i = 0; i < ports; i++)
                    item.ready[i] = 1;
                old_free_ranks(item, !cleanup_case);
                if (cleanup_case) begin
                    zero_cleanup(item);
                    arriving_abort(item);
                end else
                    rotated_batch(item);
            end
            prior = item.settled;
            number++;
            return item;
        endfunction
    endclass
endpackage
