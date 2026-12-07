class scheduler_scoreboard extends uvm_subscriber #(edge_t);
    `uvm_component_utils(scheduler_scoreboard)
    scheduler_model model;
    string fault;
    bit fault_seen;
    int samples, random_edges, trace_in, trace_out;
    int service_windows, service_available, service_dispatches;
    int strict_wins;
    bit all_lanes, stalled_neighbor, repeated_tag, closed_17, open_16;
    bit strict_on, strict_after, strict_blocked, rr_wrap, rr_sparse, empty_append;
    bit credit_equal, credit_short, credit_bound, exchange, true_empty;
    bit resume_debit, resume_no_debit, frac_short, frac_exact, max_carry, run_fill;
    bit [2:0] limiting;
    bit cursor_disable, cursor_mode, cursor_enable, direct_replace;
    bit reset_active, reset_next, reset_parked;
    bit park_alone, peer_retains, peer_drains, peer_short;
    bit wrap_parked, wrap_closed, multiple_parked, both_eligible, published_competitor;
    bit resumed_exchange, repark, strict_interrupt, strict_blocked_current;
    bit full_window, reset_two_states, isolated_updates;
    int blocked_streak[N_TX];
    bit continued_block;
    bit [N_Q-1:0] was_resumed;
    state_t last_state, last_pre;
    queue_publication_t last_append;
    port_schedule_t [N_TX-1:0] last_config;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        model = new;
    endfunction

    function void build_phase(uvm_phase phase);
        string path;
        void'($value$plusargs("fault=%s", fault));
        if ($value$plusargs("observed_out=%s", path)) begin
            trace_out = $fopen(path, "w");
            if (trace_out == 0)
                `uvm_fatal("REPLAY", "Cannot write observed edges")
        end
        if ($value$plusargs("observed_in=%s", path)) begin
            trace_in = $fopen(path, "r");
            if (trace_in == 0)
                `uvm_fatal("REPLAY", "Cannot read observed edges")
        end
    endfunction

    function string check_slots(edge_t actual, edge_t expected);
        foreach (actual.binding[e]) begin
            int count = 0;
            for (int s = 0; s < FRAME_SLOTS; s++)
                count += int'(actual.controls[e][s].write);
            if (count < int'(expected.binding[e].present))
                return "SLOT_MISSING";
            if (count > int'(expected.binding[e].present))
                return "SLOT_DUPLICATE";
            for (int s = 0; s < FRAME_SLOTS; s++) begin
                if (actual.controls[e][s] !== expected.controls[e][s])
                    return "SLOT_DESTINATION";
                if (actual.controls[e][s].write && actual.capture[e][s] !== expected.capture[e][s])
                    return "SLOT_RECORD";
            end
        end
        return "";
    endfunction

    function void cover_policy(edge_t sample);
        state_t old = sample.old_state;
        foreach (sample.binding[e]) begin
            int base = e*N_CLASS;
            int selected = int'(sample.binding[e].qid);
            int high = base + int'(sample.pins.port_config[e].strict_class);
            int q = model.inspected[e];
            bit full = old.next_owner[e].present;
            bit bind_now = sample.binding[e].present;
            bit retire = sample.pins.accept[e].beat && sample.pins.accept[e].frame_final;
            schedule_mode_t mode = sample.pins.port_config[e].mode;

            if (sample.pins.service) begin
                service_windows += int'(sample.window[e]);
                service_available += int'(sample.window[e] && model.eligible_work[e]);
                service_dispatches += int'(bind_now);
            end
            if (bind_now && old.active_owner[e].present)
                repeated_tag |= old.active_owner[e].metadata.tag_value == sample.binding[e].metadata.tag_value;
            closed_17 |= old.remaining[e] == 17 && !full && sample.pins.accept[e].beat &&
                         !sample.window[e] && (|old.active[base+:N_CLASS]);
            open_16 |= old.remaining[e] == 16 && !full && bind_now;
            direct_replace |= retire && !full && bind_now;

            if (mode == STRICT_DRR) begin
                strict_wins += int'(bind_now && selected == high && model.lower_waiting[e]);
                strict_blocked |= bind_now && selected != high && old.active[high] &&
                                  !(model.queue_fits[high] && model.port_fits[high]);
                strict_on |= bind_now && selected != high && sample.published.present &&
                             sample.published.qid == qid_t'(high);
                strict_after |= full && int'(old.next_owner[e].qid) != high &&
                                sample.published.present && sample.published.qid == qid_t'(high) && !retire;
            end
            if (mode == PACKET_RR && bind_now) begin
                rr_wrap |= selected % N_CLASS == N_CLASS-1 && sample.settled.cursor[e] == 0;
                rr_sparse |= selected % N_CLASS != int'(old.cursor[e]);
            end
            if (q >= 0) begin
                int length = int'(old.heads[q].metadata.length);
                int offered = model.offered_credit[e];
                credit_equal |= bind_now && offered == length;
                credit_short |= !bind_now && length == offered + 1;
                credit_bound |= offered == MAX_QUANTUM + MAX_FRAME_BYTES - 1;
                resume_debit |= model.visit_resumed[q] && bind_now;
                resume_no_debit |= model.visit_resumed[q] && !bind_now;
                exchange |= bind_now && old.depth[q] == 1 && sample.published.present &&
                            sample.published.qid == qid_t'(q) && sample.settled.visit_open[q] &&
                            sample.settled.deficit[q] != 0;
                true_empty |= bind_now && offered > length && old.depth[q] == 1 && !sample.settled.active[q] &&
                              sample.settled.deficit[q] == 0;
            end
            if (bind_now)
                foreach (sample.binding[neighbor])
                    stalled_neighbor |= neighbor != e && old.next_owner[neighbor].present &&
                                        !sample.pins.accept[neighbor].beat;

            if (old.cursor[e] != 0) begin
                cursor_disable |= old.running && !sample.settled.running;
                cursor_mode |= !old.running && last_config[e].mode != mode;
                cursor_enable |= !old.running && sample.settled.running;
            end
        end
        last_config = sample.pins.port_config;
    endfunction

    function void cover_tokens(edge_t sample);
        state_t old = sample.old_state;
        foreach (old.heads[q]) begin
            int e = q / N_CLASS;
            longint unsigned queue_value = 64'(old.queue_balance[q]);
            longint unsigned port_value = 64'(old.port_balance[e]);
            if (old.running && sample.window[e] && old.heads[q].present &&
                old.heads[q].metadata.length == 65) begin
                limiting[0] |= !model.queue_fits[q] && model.port_fits[q];
                limiting[1] |= model.queue_fits[q] && !model.port_fits[q];
                limiting[2] |= !model.queue_fits[q] && !model.port_fits[q];
                frac_short |= (queue_value == 64'h40_c000 || port_value == 64'h40_c000) &&
                              !(model.queue_fits[q] && model.port_fits[q]);
                frac_exact |= sample.binding[e].present && sample.binding[e].qid == qid_t'(q) &&
                              (queue_value == 64'h41_0000 || port_value == 64'h41_0000);
            end
            if (sample.pins.queue_config[q].bucket.enabled) begin
                max_carry |= old.running && old.queue_balance[q] == 32'hffff_0000 &&
                    sample.pins.queue_config[q].bucket.rate == 20'h8_0000 &&
                    sample.settled.queue_balance[q] == 32'hffff_0000;
                run_fill |= !old.running && sample.settled.running &&
                    sample.settled.queue_balance[q] == {sample.pins.queue_config[q].bucket.capacity, 16'b0};
            end
        end
    endfunction

    function string check_visit_controls(edge_t actual, edge_t expected);
        if (actual.new_park != expected.new_park)
            return "PARK_CAUSE";
        foreach (actual.new_park[e]) begin
            if (actual.settled.cursor[e] !== expected.settled.cursor[e] ||
                actual.settled.current_valid[e] !== expected.settled.current_valid[e])
                return expected.new_park[e] && model.inspected[e] >= 0 ?
                    "PARK_PEER_PRIORITY" : "VISIT_POSITION";
            if (expected.new_park[e]) begin
                int q = e*N_CLASS + int'(actual.old_state.cursor[e]);
                if (actual.settled.deficit[q] != expected.settled.deficit[q])
                    return "PARK_SAVED_CREDIT";
            end
        end
        return "";
    endfunction

    function void cover_visits(edge_t sample);
        state_t old = sample.old_state;
        foreach (sample.new_park[e]) begin
            int base = e*N_CLASS;
            int old_current = base + int'(old.cursor[e]);
            int high = base + int'(sample.pins.port_config[e].strict_class);
            int q = model.inspected[e];
            int parked_count = 0;
            int eligible_parked = 0;
            bit binds = sample.binding[e].present;
            bit strict_mode = sample.pins.port_config[e].mode == STRICT_DRR;

            for (int c = base; c < base + N_CLASS; c++) begin
                if (!old.visit_open[c] || (old.current_valid[e] && c == old_current))
                    continue;
                parked_count++;
                eligible_parked += int'(model.queue_fits[c] && model.port_fits[c]);
            end
            multiple_parked |= parked_count >= 2;
            both_eligible |= sample.window[e] && eligible_parked >= 2;
            if (last_append.present && int'(last_append.qid)/N_CLASS == e &&
                !last_pre.active[last_append.qid] && old.active[last_append.qid])
                published_competitor |= sample.window[e] && eligible_parked >= 2 &&
                    model.queue_fits[last_append.qid] && model.port_fits[last_append.qid];
            park_alone |= sample.new_park[e] && q < 0;
            peer_retains |= sample.new_park[e] && q >= 0 && binds && sample.settled.current_valid[e];
            peer_drains |= sample.new_park[e] && q >= 0 && binds && !sample.settled.current_valid[e];
            peer_short |= sample.new_park[e] && q >= 0 && !binds;
            if (sample.new_park[e])
                repark |= was_resumed[old_current];
            for (int c = base; c < base + N_CLASS; c++)
                if (!sample.settled.visit_open[c])
                    was_resumed[c] = 0;
            if (q >= 0 && binds && model.visit_resumed[q]) begin
                was_resumed[q] = sample.settled.current_valid[e];
                resumed_exchange |= old.depth[q] == 1 && sample.published.present &&
                                    sample.published.qid == qid_t'(q) && sample.settled.current_valid[e];
            end
            if (q == base + N_CLASS-1 && sample.settled.cursor[e] == 0) begin
                wrap_parked |= sample.settled.visit_open[base];
                wrap_closed |= !sample.settled.visit_open[base];
            end
            if (sample.window[e] && !old.current_valid[e] && old.visit_open[old_current] &&
                !(model.queue_fits[old_current] && model.port_fits[old_current]) && q < 0 && !binds)
                blocked_streak[e]++;
            else
                blocked_streak[e] = 0;
            continued_block |= blocked_streak[e] >= 3;
            full_window |= old.next_owner[e].present && !sample.window[e] &&
                           (old.current_valid[e] || parked_count != 0);
            strict_interrupt |= strict_mode && old.current_valid[e] && binds &&
                                sample.binding[e].qid == qid_t'(high);
            strict_blocked_current |= strict_mode && old.current_valid[e] && q >= 0 && binds &&
                                      old.active[high] && !(model.queue_fits[high] && model.port_fits[high]);
            if (q >= 0 && binds)
                foreach (sample.binding[n])
                    isolated_updates |= n != e && model.inspected[n] >= 0 && sample.binding[n].present &&
                        sample.settled.current_valid[e] != sample.settled.current_valid[n];
        end
        last_pre = old;
        last_append = sample.published;
    endfunction

    function void write(edge_t sample);
        edge_t expected;
        edge_t saved;
        string diagnosis;
        samples++;
        if (sample.pins.rst_n && sample.pins.random_work && sample.old_state.running)
            random_edges++;
        if (!sample.pins.rst_n) begin
            foreach (last_state.active_owner[e]) begin
                reset_active |= last_state.active_owner[e].present;
                reset_next |= last_state.next_owner[e].present;
            end
            foreach (model.visits[q]) begin
                if (model.visits[q] == scheduler_model::PARKED) begin
                    reset_parked = 1;
                    reset_two_states |= last_state.current_valid[q/N_CLASS];
                end
            end
            was_resumed = '0;
        end
        if (sample.published.present)
            empty_append |= !sample.old_state.active[sample.published.qid];
        expected.published = '0;
        expected.dispatched = '0;
        expected.selection = '0;
        expected.binding = '0;
        expected.capture = '0;
        expected.controls = '0;
        model.advance(sample.pins, expected);
        diagnosis = check_visit_controls(sample, expected);
        if (diagnosis != "") begin
            if (diagnosis != fault || fault_seen)
                `uvm_fatal(diagnosis, $sformatf("Unexpected transition at edge %0d", samples))
            fault_seen = 1;
            `uvm_info(diagnosis, $sformatf("Detected visit corruption at edge %0d", samples), UVM_LOW)
            // Reconcile the deliberately altered observation before checking the rest of the edge.
            sample.new_park = expected.new_park;
            sample.settled.cursor = expected.settled.cursor;
            sample.settled.current_valid = expected.settled.current_valid;
            sample.settled.deficit = expected.settled.deficit;
        end
        if (sample.old_state !== expected.old_state || sample.settled !== expected.settled)
            `uvm_fatal("STATE", $sformatf("Edge %0d expected old=%h settled=%h, sampled old=%h settled=%h",
                samples, expected.old_state, expected.settled, sample.old_state, sample.settled))
        if (sample.published !== expected.published || sample.selection !== expected.selection ||
            sample.binding !== expected.binding || sample.dispatched !== expected.dispatched ||
            sample.window !== expected.window)
            `uvm_fatal("EVENT", $sformatf("Edge %0d expected binding=%h and window=%b, sampled binding=%h and window=%b",
                samples, expected.binding, expected.window, sample.binding, sample.window))
        diagnosis = check_slots(sample, expected);
        if (diagnosis != "") begin
            if (diagnosis != fault || fault_seen)
                `uvm_fatal(diagnosis, $sformatf("Unexpected slot observation at edge %0d", samples))
            fault_seen = 1;
            `uvm_info(diagnosis, $sformatf("Detected slot corruption at edge %0d", samples), UVM_LOW)
        end

        all_lanes |= count_bindings(sample.binding) == N_TX;
        cover_policy(sample);
        cover_visits(sample);
        cover_tokens(sample);
        last_state = sample.settled;
        if (trace_out != 0)
            $fdisplay(trace_out, "%h", sample);
        if (trace_in != 0 && ($fscanf(trace_in, "%h", saved) != 1 || saved !== sample))
            `uvm_fatal("REPLAY", $sformatf("Observed edge %0d differs", samples))
    endfunction

    function int count_bindings(lanes_t bindings);
        int count = 0;
        foreach (bindings[e])
            count += int'(bindings[e].present);
        return count;
    endfunction

    function void need(bit hit, string label);
        if (!hit)
            `uvm_error("COVERAGE", label)
        else
            `uvm_info("COVERAGE", label, UVM_LOW)
    endfunction

    function void finish(int driven, bit directed_only, bit probe_neighbor);
        edge_t surplus;
        if (samples != driven || !model.empty())
            `uvm_fatal("DRAIN", "Missing samples or residual queue or frame ownership")
        if (fault != "" && !fault_seen)
            `uvm_fatal("MISSING_DETECTOR", fault)
        if (trace_in != 0 && $fscanf(trace_in, "%h", surplus) == 1)
            `uvm_fatal("REPLAY", "Surplus observed edge in replay")
        if (trace_in != 0)
            $fclose(trace_in);
        if (trace_out != 0)
            $fclose(trace_out);
        if (!probe_neighbor) begin
            need(all_lanes && stalled_neighbor && repeated_tag, "simultaneous egresses, neighboring stall and repeated tag");
            need(closed_17 && open_16 && strict_wins >= 3 && strict_on && strict_after && strict_blocked,
                 "binding threshold and strict visibility or eligibility");
            need(rr_wrap && rr_sparse && empty_append, "sparse wrapped packet rotation and empty append");
            need(credit_equal && credit_short && credit_bound && exchange && true_empty, "DRR credit and emptiness");
            need(resume_debit && resume_no_debit, "parked resume with and without debit");
            need(frac_short && frac_exact && max_carry && run_fill && (&limiting), "bucket boundary and RUN fill");
            need(cursor_disable && cursor_mode && cursor_enable && direct_replace, "cursor and immediate replacement");
            need(reset_active && reset_next && reset_parked, "reset of active, successor and parked state");
            need(park_alone, "new park alone");
            need(peer_retains && peer_drains && peer_short, "park peer retains, drains and fails deficit");
            need(wrap_parked && wrap_closed && continued_block, "cursor wrap and repeated blocked opportunities");
            need(multiple_parked && both_eligible && published_competitor, "parked eligibility crossing and competing append");
            need(resumed_exchange && repark, "resumed singleton exchange and subsequent legitimate park");
            need(strict_interrupt && strict_blocked_current, "strict interruption and token-blocked lower service");
            need(full_window && reset_two_states && isolated_updates, "full slots, reset of current and parked, isolated egress updates");
            need(directed_only || random_edges >= 1024, "random active edges");
            need(service_available > 0 && service_available == service_dispatches, "RR service on every eligible window");
        end
        `uvm_info("SCHEDULER_UVM_COMPLETE",
            $sformatf("edges=%0d random_active=%0d RR_windows=%0d RR_eligible=%0d RR_dispatches=%0d RR_idle=%0d RR_bubbles=%0d",
                samples, random_edges, service_windows, service_available, service_dispatches,
                service_windows-service_available, service_available-service_dispatches), UVM_LOW)
    endfunction
endclass
