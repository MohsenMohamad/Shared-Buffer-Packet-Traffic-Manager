    function automatic int short_count(int size);
        return size > 2 ? 2 : size;
    endfunction

    function automatic bit permanently_blocked(policy_t policy, decision_t decision);
        int minimum_sum, extra, unborrowed, queue_id;
        if (!decision.route_valid || decision.demand == 0)
            return 0;
        queue_id = int'(decision.qid);
        if (!policy.dynamic_policy)
            return decision.demand > int'(policy.limit[queue_id]);
        for (int q = 0; q < width_ports * CLASS_COUNT; q++)
            minimum_sum += int'(policy.minimum[q]);
        extra = int'(decision.demand) - int'(policy.minimum[queue_id]);
        if (extra <= 0)
            return 0;
        unborrowed = (profile == SMALL ? 16 : 1024) - minimum_sum - extra;
        return unborrowed < 0 || extra > int'(policy.alpha[queue_id]) * unborrowed / 256;
    endfunction

    task automatic sample_dynamic_cross(policy_t policy, decision_t decision, pool_t prefix,
                                        int relation_to_prefix, bit randomized);
        int qid, old_held, minimum, next_held, old_excess, next_excess;
        int minimum_sum, free_protected, post, shape, room, relation, product, fraction;
        if (!policy.dynamic_policy || prefix.free_desc == 0 || prefix.unreserved < decision.demand)
            return;
        qid = int'(decision.qid);
        old_held = int'(prefix.held[qid]);
        minimum = int'(policy.minimum[qid]);
        next_held = old_held + int'(decision.demand);
        old_excess = old_held > minimum ? old_held - minimum : 0;
        next_excess = next_held > minimum ? next_held - minimum : 0;
        for (int q = 0; q < width_ports * CLASS_COUNT; q++) begin
            minimum_sum += int'(policy.minimum[q]);
            if (policy.minimum[q] > prefix.held[q])
                free_protected += int'(policy.minimum[q]) - int'(prefix.held[q]);
        end
        minimum_sum = minimum_sum == 0 ? 0 :
            minimum_sum == (profile == SMALL ? 16 : 1024) ? 2 : 1;
        if (next_held <= minimum) begin
            shape = next_held == minimum ? AT_LIMIT : PROTECTED;
            gate.observe(randomized, DYN, key("shape", minimum_sum, shape, 3, 3));
            return;
        end
        shape = old_held < minimum ? CROSSING : old_held == minimum ? FROM_LIMIT : ABOVE_LIMIT;
        post = int'(prefix.unreserved) - free_protected - (next_excess - old_excess);
        product = int'(policy.alpha[qid]) * post;
        relation = post <= 0 ? 2 : compare(next_excess, product / 256);
        room = post < 0 ? 0 : post == 0 ? 1 : 2;
        gate.observe(randomized, DYN, key("shape", minimum_sum, shape, room, relation));
        if (post <= 0)
            return;
        fraction = int'(product % 256 != 0);
        gate.observe(randomized, DYN,
                     key("rounding", alpha_class(int'(policy.alpha[qid])), fraction, relation));
        gate.observe(randomized, DYN, key("prefix_compare", relation_to_prefix, relation));
        if (product > 65535)
            gate.observe(randomized, DYN, "product_over_16_bits");
    endtask

    task automatic sample_admission_cross(edge_t e, bit randomized);
        pool_t prefix;
        int rank, return_mask, first_rejected;
        bit [QUEUES-1:0] earlier_queues, earlier_grants;
        prefix = e.old.pool;
        for (int lane = 0; lane <= width_ports; lane++) begin
            if (e.pool_return[lane].has_cell)
                return_mask |= 1;
            if (e.pool_return[lane].done)
                return_mask |= 2;
        end
        if (!e.decision[0].present)
            gate.observe(randomized, ADM, key("empty_scan", int'(e.old.admit_cursor)));
        first_rejected = int'(e.decision[0].result != 0);
        for (int j = 0; j < width_ports; j++) begin
            decision_t decision;
            int result, offset, qid, relationship, compared_limit, prefix_relation;
            bit same_qid, different_qid;
            decision = e.decision[j];
            if (!decision.present)
                break;
            case (decision.reason)
                BAD_ROUTE: result = ROUTE;
                BAD_LENGTH: result = LENGTH;
                NO_DESCRIPTOR: result = DESC_SHORT;
                NO_CELLS: result = CELL_SHORT;
                QUEUE_LIMIT: result = permanently_blocked(e.policy, decision) ? PERMANENT : TEMPORARY;
                default: result = GRANT;
            endcase
            if (decision.result == 0)
                result = GRANT;
            offset = (int'(decision.ingress_port) + width_ports - int'(e.old.admit_cursor)) % width_ports;
            gate.observe(randomized, ADM, key("cursor", int'(e.old.admit_cursor), j, offset, first_rejected));
            gate.observe(randomized, ADM, key("reason", j, rank, result, return_mask));
            if (decision.route_valid && decision.demand != 0) begin
                qid = int'(decision.qid);
                same_qid = earlier_queues[qid];
                different_qid = $countones(earlier_queues) > int'(same_qid);
                relationship = int'(same_qid) + 2 * int'(different_qid);
                if (j != 0)
                    gate.observe(randomized, ADM, key("queue", j, relationship, result));
                earlier_queues[qid] = 1;
                gate.observe(randomized, ADM, key("descriptor_supply",
                             int'(e.old.pool.free_desc != 0), int'(prefix.free_desc != 0),
                             int'((return_mask & 2) != 0)));
                gate.observe(randomized, ADM, key("cell_supply",
                             int'(e.old.pool.unreserved >= decision.demand),
                             int'(prefix.unreserved >= decision.demand),
                             int'((return_mask & 1) != 0)));
                if (prefix.free_desc == 1 && (return_mask & 2) != 0)
                    gate.observe(randomized, ADM, "last_old_descriptor");
                if (prefix.unreserved == decision.demand && (return_mask & 1) != 0)
                    gate.observe(randomized, ADM, "last_old_credit");
                if (!e.policy.dynamic_policy) begin
                    compared_limit = compare(int'(prefix.held[qid]) + int'(decision.demand),
                                             int'(e.policy.limit[qid]));
                    gate.observe(randomized, ADM, key("static_limit", result, compared_limit));
                end
                prefix_relation = earlier_grants[qid] ? 1 : rank != 0 ? 2 : 0;
                sample_dynamic_cross(e.policy, decision, prefix, prefix_relation, randomized);
            end
            if (e.reserve[j].present) begin
                qid = int'(e.reserve[j].qid);
                prefix.unreserved -= e.reserve[j].cells;
                prefix.free_desc--;
                prefix.held[qid] += 11'(e.reserve[j].cells);
                earlier_grants[qid] = 1;
                rank++;
            end
        end
    endtask

    typedef struct packed {
        bit pending, completed, deferred;
        int descriptor, phase, assigned;
    } lifetime_t;

    class cross_history;
        int offset[PORTS], length[PORTS];
        int writes[DESCS];
        int receive_owner[PORTS], close_owner[PORTS], close_position[PORTS];
        longint unsigned close_edge[PORTS];
        bit [PORTS-1:0] has_close;
        bit canceled_owner[DESCS];
        int canceled_size[DESCS];
        bit [PORTS-1:0] held_capture;
        bit [PORTS-1:0][7:0] status_ready;
        lifetime_t lifetime[PORTS];
        bit prior_final, prior_return;
    endclass

    task automatic sample_capacity_cross(edge_t e, bit randomized, cross_history history);
        for (int p = 0; p < width_ports; p++) begin
            int depth, occupancy, completion_count, head, tail;
            bit accepted_old;
            depth = int'(e.old.capture_depth[p]);
            gate.observe(randomized, CAP, key("capture", depth, int'(e.pop[p]),
                         int'(e.ready[p]), int'(e.offered[p].valid)));
            if (history.held_capture[p] && e.capture[p])
                gate.observe(randomized, CAP, "capture_hold_release");
            history.held_capture[p] = e.offered[p].valid && !e.ready[p];
            occupancy = int'(e.old.stage_depth[p]);
            gate.observe(randomized, CAP, key("live_stage", occupancy));
            accepted_old = e.write_accept && e.write_grant.ingress_port == p;
            if (accepted_old)
                gate.observe(randomized, CAP, key("old_stage_write", occupancy));
            if (accepted_old && history.has_close[p] &&
                int'(e.write_grant.descriptor) == history.close_owner[p] &&
                int'(e.write_grant.position) == history.close_position[p] &&
                e.pre_edge == history.close_edge[p] + 1)
                gate.observe(randomized, CAP, "stage_registered_close");
            occupancy = int'(e.old.status_depth[p]);
            head = int'(e.old.status_head[p]);
            tail = int'(e.old.status_tail[p]);
            gate.observe(randomized, CAP, key("status_depth", occupancy));
            if (e.status_pop[p]) begin
                gate.observe(randomized, CAP, key("status_pop", occupancy));
                if (head == 7)
                    gate.observe(randomized, CAP, "status_head_wrap");
            end else if (occupancy != 0 && !history.status_ready[p][head] &&
                         history.status_ready[p] != 0) begin
                gate.observe(randomized, CAP, "younger_ready_behind_old");
            end
            if (e.status_insert[p]) begin
                gate.observe(randomized, CAP, key("status_insert", occupancy));
                if (tail == 7)
                    gate.observe(randomized, CAP, "status_tail_wrap");
            end
            if (occupancy == 8 && e.status_pop[p] && e.status_insert[p])
                gate.observe(randomized, CAP, "status_full_exchange");
            if (occupancy == 8 && !e.status_pop[p] && !e.status_insert[p] &&
                e.old.capture_depth[p] != 0 && !e.pop[p] &&
                !e.old.assembling[p] && !e.old.draining[p] && !e.old.cleanup_pending[p])
                gate.observe(randomized, CAP, "status_full_hold");
            completion_count = $countones(e.status_ready_write[p]);
            if (completion_count != 0)
                gate.observe(randomized, CAP, key("status_merge", completion_count,
                             int'(e.status_insert[p]), int'(e.status_pop[p])));
            if (e.status_pop[p])
                history.status_ready[p][head] = 0;
            if (e.status_insert[p])
                for (int j = 0; j < width_ports; j++)
                    if (e.decision[j].present && int'(e.decision[j].ingress_port) == p)
                        history.status_ready[p][tail] = e.decision[j].result != 0;
            history.status_ready[p] |= e.status_ready_write[p];
        end
    endtask

    task automatic sample_framing_cross(edge_t e, bit randomized, cross_history history);
        int descriptor, old_written, staged, partial, consumed, remaining, phase, error_class, choice;
        bit [7:0] correct_keep;
        for (int j = 0; j < width_ports; j++) begin
            if (e.reserve[j].present) begin
                descriptor = int'(e.reserve[j].descriptor);
                history.writes[descriptor] = 0;
                history.receive_owner[e.decision[j].ingress_port] = descriptor;
                if (history.canceled_owner[descriptor]) begin
                    gate.observe(randomized, FMT, key("reuse", history.canceled_size[descriptor]));
                    history.canceled_owner[descriptor] = 0;
                end
            end
        end
        for (int p = 0; p < width_ports; p++) begin
            if (e.first[p]) begin
                history.offset[p] = 0;
                history.length[p] = int'(e.popped[p].metadata.length);
            end
            if (e.abort_mark[p].present) begin
                descriptor = int'(e.abort_mark[p].descriptor);
                consumed = history.offset[p];
                remaining = history.length[p] - consumed;
                correct_keep = remaining >= 8 ? 8'hff : 8'((1 << remaining) - 1);
                phase = e.first[p] ? FIRST :
                        remaining <= 8 ? (remaining == 8 ? FINAL_FULL : FINAL_PARTIAL) :
                        consumed % 64 == 0 ? BOUNDARY : INTERIOR;
                error_class = int'(e.popped[p].beat.keep != correct_keep);
                if (e.popped[p].beat.last && remaining > 8)
                    error_class |= 2;
                if (!e.popped[p].beat.last && remaining <= 8)
                    error_class |= 4;
                gate.observe(randomized, FMT, key("framing", phase, error_class));
                old_written = history.writes[descriptor];
                staged = consumed / 64 - old_written;
                partial = int'(consumed % 64 != 0);
                choice = 0;
                if (e.write_grant.present && e.write_grant.descriptor == descriptor)
                    choice = e.write_grant.canceled ? 1 : 2;
                else if (e.write_accept)
                    gate.observe(randomized, FMT, "preserve_unrelated_write");
                gate.observe(randomized, FMT, key("material", short_count(old_written),
                                                 staged, partial, choice));
                history.lifetime[p] = '{1, 0, 0, descriptor, phase,
                                         short_count(int'(e.abort_mark[p].assigned_cells))};
                if (history.length[p] == (profile == SMALL ? 192 : 1536))
                    gate.observe(randomized, FMT, "maximum_length_abort");
            end
            if (e.assembly_write[p])
                history.offset[p] += $countones(e.popped[p].beat.keep);
            if (e.assembly_close[p]) begin
                history.has_close[p] = 1;
                history.close_edge[p] = e.pre_edge;
                history.close_owner[p] = history.receive_owner[p];
                history.close_position[p] = (history.offset[p] - 1) / 64;
            end
            if (history.lifetime[p].pending) begin
                bit completed, drained;
                completed = e.cleanup_grant && int'(e.cleanup_ingress) == p && e.cleanup.done;
                drained = !e.settled.draining[p];
                if (completed || history.lifetime[p].completed) begin
                    if (drained) begin
                        gate.observe(randomized, FMT, key("drain_order", history.lifetime[p].phase,
                                     history.lifetime[p].assigned,
                                     history.lifetime[p].completed ? 2 : e.old.draining[p] ? 1 : 0));
                        history.lifetime[p] = '0;
                    end else history.lifetime[p].completed = 1;
                end
            end
        end
        if (e.write_accept)
            history.writes[e.write_grant.descriptor]++;
        if (e.cleanup_grant) begin
            int p;
            p = int'(e.cleanup_ingress);
            if (e.cleanup_lookup.present)
                gate.observe(randomized, FMT, "ordered_lookup_reclaim");
            if (e.cleanup.has_cell && e.old.draining[p])
                gate.observe(randomized, FMT, "reclaim_during_drain");
        end
    endtask

    task automatic sample_completion_cross(edge_t e, bit randomized, cross_history history);
        lifetime_t pending;
        int p;
        if (!e.cleanup_grant)
            return;
        p = int'(e.cleanup_ingress);
        pending = history.lifetime[p];
        if (e.cleanup.done) begin
            gate.observe(randomized, FMT, key("finish", pending.assigned, int'(pending.deferred)));
            history.canceled_owner[pending.descriptor] = 1;
            history.canceled_size[pending.descriptor] = pending.assigned;
        end else if (!e.cleanup_lookup.present)
            history.lifetime[p].deferred = 1;
    endtask

    task automatic sample_write_ecn_cross(edge_t e, bit randomized, cross_history history);
        int count, qid, new_credit, tx_credit, cleanup_kind, abort_credit, relation;
        for (int lane = 0; lane <= width_ports; lane++)
            count += int'(e.pool_return[lane].has_cell);
        history.prior_return = count != 0 || e.cleanup.done;
        if (e.ram_write.present || e.publication.present || count != 0)
            gate.observe(randomized, WRITE_RETURN, key("overlap", int'(e.ram_write.present),
                         int'(e.publication.present), count, int'(e.cleanup.has_cell)));
        if (e.ram_write.present)
            gate.observe(randomized, WRITE_RETURN, key("write_kind",
                         int'(e.write_grant.final_cell), int'(e.link_append.present)));
        if (e.publication.present && history.prior_final)
            gate.observe(randomized, WRITE_RETURN, "publication_after_final");
        if (e.final_record.present && history.prior_final)
            gate.observe(randomized, WRITE_RETURN, "successive_final_writes");
        history.prior_final = e.final_record.present;
        if (!e.publication.present)
            return;
        qid = int'(e.publication.qid);
        for (int j = 0; j < width_ports; j++)
            if (e.reserve[j].present && e.reserve[j].qid == qid)
                new_credit += int'(e.reserve[j].cells);
        for (int p = 0; p < width_ports; p++)
            if (e.pool_return[p].has_cell && e.pool_return[p].qid == qid)
                tx_credit++;
        if (e.cleanup.present && e.cleanup.qid == qid) begin
            cleanup_kind = e.cleanup.done ? 2 : 1;
            abort_credit = e.cleanup.done ? int'(e.cleanup.released) : 0;
        end
        relation = compare(int'(e.old.pool.held[qid]), int'(e.policy.threshold[qid]));
        gate.observe(randomized, ECN, key("pre_h", int'(e.publication.original_ecn),
                     int'(e.policy.ecn_enable[qid]), relation, int'(new_credit != 0),
                     int'(tx_credit != 0), cleanup_kind));
        gate.observe(randomized, ECN, key("net_credit", relation,
                     compare(new_credit - tx_credit - abort_credit, 0)));
    endtask

    function automatic bit [11:0] interrupted_phases(state_t settled, cross_history history);
        bit [11:0] phases;
        phases[RESET_CAPTURE] = |settled.capture_depth;
        phases[RESET_STAGE] = |settled.stage_depth;
        phases[RESET_PUBLICATION] = settled.publication_pending;
        phases[RESET_STATUS] = |settled.status_depth;
        phases[RESET_DRAIN] = |settled.draining;
        phases[RESET_CLEANUP] = |settled.cleanup_pending;
        phases[RESET_RETURN] = history.prior_return;
        for (int p = 0; p < width_ports; p++) begin
            phases[RESET_FULL_CAPTURE] |= settled.capture_depth[p] == 2;
            phases[RESET_PARTIAL] |= settled.assembling[p] && history.offset[p] % 64 != 0;
        end
        phases[RESET_CAPTURE_CLEANUP] = phases[RESET_CAPTURE] && phases[RESET_CLEANUP];
        phases[RESET_STAGE_STATUS] = phases[RESET_STAGE] && phases[RESET_STATUS];
        phases[RESET_PUBLICATION_RETURN] = phases[RESET_PUBLICATION] && phases[RESET_RETURN];
        return phases;
    endfunction

    task automatic sample_interrupted_drains(bit randomized, cross_history history);
        for (int p = 0; p < width_ports; p++) begin
            if (history.held_capture[p])
                gate.observe(randomized, CAP, "capture_hold_reset");
            if (history.lifetime[p].pending)
                gate.observe(randomized, FMT, key("drain_order", history.lifetime[p].phase,
                             history.lifetime[p].assigned, 3));
        end
    endtask
