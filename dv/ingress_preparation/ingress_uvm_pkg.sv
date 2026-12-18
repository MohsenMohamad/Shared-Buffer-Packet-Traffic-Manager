package ingress_uvm_pkg;
    timeunit 1ns;
    timeprecision 1ps;
    import uvm_pkg::*;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;
    import ingress_oracle_pkg::*;
    import ingress_policy_pkg::verdict_t;
    import ingress_fixture_pkg::*;
    `include "uvm_macros.svh"
    `include "ingress_physical_sink_agents.svh"

    class sampled_edge extends uvm_sequence_item;
        `uvm_object_utils(sampled_edge)
        edge_t record;

        function new(string name = "sampled_edge");
            super.new(name);
        endfunction
    endclass

    class ingress_test_config extends uvm_object;
        `uvm_object_utils(ingress_test_config)
        virtual ingress_trace_if signals;
        int profile = PRIMARY;
        bit active = 1;
        string scenario = "rotation";
        string fault;
        string workload_name;
        string save_path, replay_path;
        string expected_alarm;
        longint unsigned alarm_edge;

        function new(string name = "ingress_test_config");
            super.new(name);
        endfunction
    endclass

    class ingress_sampler extends uvm_monitor;
        `uvm_component_utils(ingress_sampler)
        uvm_analysis_port #(sampled_edge) samples;
        ingress_test_config cfg;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            samples = new("samples", this);
        endfunction

        task run_phase(uvm_phase phase);
            sampled_edge item;
            forever begin
                @(posedge cfg.signals.clk or negedge cfg.signals.rst_n);
                item = new("edge");
                item.record = cfg.signals.pins;
                item.record.rst_n = cfg.signals.rst_n;
                #2ns;
                item.record.settled = cfg.signals.settled;
                item.record.settled_edge = cfg.signals.settled_edge;
                samples.write(item);
            end
        endtask
    endclass

    class ingress_fixture_driver extends uvm_driver #(sampled_edge);
        `uvm_component_utils(ingress_fixture_driver)
        ingress_test_config cfg;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            sampled_edge item;
            edge_t raw;
            forever begin
                seq_item_port.get_next_item(item);
                raw = item.record;
                cfg.signals.pins = raw;
                cfg.signals.pins.settled = '0;
                cfg.signals.pins.settled_edge = 0;
                if (raw.reset_assertion) begin
                    cfg.signals.rst_n = 1;
                    #1ns;
                    cfg.signals.rst_n = 0;
                end else begin
                    cfg.signals.rst_n = raw.rst_n;
                    #1ns;
                    cfg.signals.clk = 1;
                end
                #1ns;
                cfg.signals.settled = raw.settled;
                cfg.signals.settled_edge = raw.settled_edge;
                #3ns;
                cfg.signals.clk = 0;
                seq_item_port.item_done();
            end
        endtask
    endclass

    class ingress_trace_agent extends uvm_agent;
        `uvm_component_utils(ingress_trace_agent)
        ingress_test_config cfg;
        ingress_sampler monitor;
        ingress_fixture_driver driver;
        uvm_sequencer #(sampled_edge) sequencer;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            monitor = ingress_sampler::type_id::create("monitor", this);
            monitor.cfg = cfg;
            if (cfg.active) begin
                driver = ingress_fixture_driver::type_id::create("driver", this);
                driver.cfg = cfg;
                sequencer = new("sequencer", this);
            end
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            if (cfg.active)
                driver.seq_item_port.connect(sequencer.seq_item_export);
        endfunction
    endclass

    class ingress_checked_bins extends uvm_subscriber #(sampled_edge);
        `uvm_component_utils(ingress_checked_bins)
        bit reject_grant_hole, write_exchange, linked_write;
        int unsigned reset_samples;
        bit marked_publish, final_return, last_drain;
        int unsigned cleanup_only, cleanup_release;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void write(sampled_edge item);
            edge_t edge_record;
            edge_record = item.record;
            reset_samples += int'(edge_record.reset_assertion);
            reject_grant_hole |= edge_record.decision[0].present &&
                edge_record.decision[0].result == 1 && !edge_record.reserve[0].present &&
                edge_record.reserve[1].present;
            write_exchange |= edge_record.write_accept && edge_record.assembly_close[1];
            linked_write |= edge_record.link_append.present && edge_record.final_record.present;
            marked_publish |= edge_record.queue_append.present && edge_record.queue_append.mark;
            final_return |= edge_record.pool_return[0].present && edge_record.pool_return[0].done;
            last_drain |= edge_record.discard[0] && edge_record.popped[0].beat.last &&
                          !edge_record.first[0];
            if (edge_record.cleanup_grant && !edge_record.cleanup.present)
                cleanup_only++;
            if (edge_record.cleanup.done && !edge_record.cleanup.has_cell)
                cleanup_release++;
        endfunction

        function void verify(ingress_test_config cfg);
            if (cfg.scenario inside {"rotation", "epoch"}) begin
                if (!(reset_samples == (cfg.scenario == "epoch" ? 2 : 1) &&
                      reject_grant_hole && write_exchange &&
                      linked_write && marked_publish && final_return))
                    `uvm_fatal("MISSING_BIN", "Required rotation fixture bin did not close")
                `uvm_info("TM18_BINS", "rotation 6/6", UVM_NONE)
            end else begin
                int expected_releases;
                case (cfg.scenario)
                    "cleanup": expected_releases = cfg.profile == SMALL ? 1 : 4;
                    "arrival_defer", "prior_arrival_defer": expected_releases = 2;
                    default: expected_releases = 1;
                endcase
                if (reset_samples != 1 || !last_drain ||
                    cleanup_release != expected_releases ||
                    cleanup_only != (cfg.scenario inside {"defer", "isolated_defer", "arrival_defer", "prior_arrival_defer"} ? 1 : 0))
                    `uvm_fatal("MISSING_BIN", "Required cleanup witness multiplicity did not close")
                `uvm_info("TM18_BINS", $sformatf("cleanup done=%0d defer=%0d", cleanup_release,
                          cleanup_only), UVM_NONE)
            end
        endfunction
    endclass

    class removed_rank_detector extends ingress_oracle;
        function new(int profile);
            super.new(profile);
        endfunction

        virtual function void check(bit condition, string detector);
            if (detector != "RANK_FREE")
                super.check(condition, detector);
        endfunction
    endclass

    class wrong_retirement_delta extends ingress_oracle;
        function new(int profile);
            super.new(profile);
        endfunction

        virtual function void retire_component(edge_t e, bit [DESCS-1:0] old_published);
            super.retire_component(e, old_published);
            if (e.pre_edge == 18 && e.pool_return[0].has_cell && !e.pool_return[0].done)
                owner[e.pool_return[0].descriptor].retired--;
        endfunction
    endclass

    class ingress_scoreboard extends uvm_subscriber #(sampled_edge);
        `uvm_component_utils(ingress_scoreboard)
        ingress_oracle oracle;
        ingress_test_config cfg;
        uvm_analysis_port #(sampled_edge) checked;
        int trace_file, replay_reference;
        bit matched_alarm;
        int unsigned observed;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            checked = new("checked", this);
        endfunction

        function void start_of_simulation_phase(uvm_phase phase);
            removed_rank_detector test_only;
            wrong_retirement_delta bad_model;
            super.start_of_simulation_phase(phase);
            if (cfg.fault == "disable_rank") begin
                test_only = new(cfg.profile);
                oracle = test_only;
            end else if (cfg.fault == "wrong_model_delta") begin
                bad_model = new(cfg.profile);
                oracle = bad_model;
            end else
                oracle = new(cfg.profile);
            if (cfg.replay_path != "") begin
                replay_reference = $fopen(cfg.replay_path, "r");
                if (replay_reference == 0)
                    `uvm_fatal("REPLAY_OPEN", "Unable to open replay reference")
            end
            if (cfg.save_path != "") begin
                trace_file = $fopen(cfg.save_path, "w");
                if (trace_file == 0)
                    `uvm_fatal("RECORD_OPEN", "Unable to open sampled trace")
            end
        endfunction

        function void write(sampled_edge item);
            string found, line;
            edge_t replay_record;
            if (replay_reference != 0) begin
                if ($fgets(line, replay_reference) == 0 || $sscanf(line, "%h", replay_record) != 1 ||
                    item.record !== replay_record)
                    `uvm_fatal("REPLAY_EXACT", "Resampled observation differs from sealed replay")
            end
            if (trace_file != 0)
                $fdisplay(trace_file, "%h", item.record);
            if (matched_alarm)
                return;
            observed++;
            found = oracle.observe(item.record);
            if (cfg.fault == "disable_rank" && item.record.pre_edge == cfg.alarm_edge &&
                found == "") begin
                matched_alarm = 1;
                `uvm_info("TM18_DETECTOR", "QUALIFICATION_MISSED RANK_FREE at edge 6", UVM_NONE)
                return;
            end
            if (found != "") begin
                if (found != cfg.expected_alarm || item.record.pre_edge != cfg.alarm_edge)
                    `uvm_fatal(found, $sformatf("Unexpected first alarm at %0d for %s",
                               item.record.pre_edge, cfg.fault))
                matched_alarm = 1;
                `uvm_info("TM18_DETECTOR", $sformatf("%s %0d", found, item.record.pre_edge), UVM_NONE)
            end else
                checked.write(item);
        endfunction

        function void verify();
            string shutdown, extra;
            if (replay_reference != 0) begin
                if ($fgets(extra, replay_reference) != 0)
                    `uvm_fatal("REPLAY_EXACT", "Unconsumed replay samples")
                $fclose(replay_reference);
                `uvm_info("TM18_REPLAY_EXACT", $sformatf("%0d observations", observed), UVM_NONE)
            end
            if (trace_file != 0)
                $fclose(trace_file);
            if (observed == 0)
                `uvm_fatal("EMPTY", "No edge observations")
            if (cfg.expected_alarm == "NONEMPTY_SHUTDOWN") begin
                shutdown = oracle.finish();
                if (shutdown != cfg.expected_alarm)
                    `uvm_fatal("SHUTDOWN_DETECTOR", "Live work must fail shutdown")
                `uvm_info("TM18_DETECTOR", shutdown, UVM_NONE)
            end else if (cfg.expected_alarm != "") begin
                if (!matched_alarm)
                    `uvm_fatal("DETECTOR_DID_NOT_FIRE", cfg.expected_alarm)
            end else if (oracle.finish() != "")
                `uvm_fatal("NONEMPTY_SHUTDOWN", "Frame, status, or resource ownership remains")
            if (cfg.scenario == "epoch" &&
                !(oracle.canceled_descriptors == 1 && oracle.canceled_cells == 2 &&
                  oracle.canceled_statuses == 1 && oracle.canceled_beats == 0))
                `uvm_fatal("RESET_CANCELLATION", "Expected one pending publication and two live cells")
        endfunction
    endclass

    class ingress_fixture_sequence extends uvm_sequence #(sampled_edge);
        `uvm_object_utils(ingress_fixture_sequence)
        ingress_test_config cfg;

        function new(string name = "ingress_fixture_sequence");
            super.new(name);
        endfunction

        task send(edge_t raw);
            sampled_edge item;
            item = new("raw");
            start_item(item);
            item.record = raw;
            finish_item(item);
        endtask

        function void corrupt(ref edge_t raw);
            case (cfg.fault)
                "mixed_edge": raw.settled_edge++;
                "wrong_prefix": raw.decision[0].ingress_port = 1;
                "wrong_cursor": raw.settled.admit_cursor = 0;
                "duplicate_rank", "disable_rank": raw.rank_id[1] = raw.rank_id[0];
                "bypass": raw.pop[0] = 1;
                "bad_data": raw.ram_write.data[0] ^= 1;
                "bad_link": raw.link_append.predecessor = 4;
                "bad_mark": raw.publication.mark = 0;
                "bad_publish_time": raw.publication = raw.final_record;
                "phantom_grant": raw.write_grant.present = 1;
                "double_release": raw.pool_return[1] = raw.pool_return[0];
                "status_reorder": begin
                    raw.pulse[1] = '{1, COMMITTED, 16'd65, 8'd0, 8'd0, 16'd7};
                    raw.status_pop[1] = 1;
                end
                "stale_reset": raw.ram_write.present = 1;
                "skip_cleanup": raw.cleanup_grant = 0;
                "phantom_cleanup": raw.cleanup_grant = 1;
                "late_cleanup": begin
                    raw.cleanup = '0;
                    raw.pool_return[4] = '0;
                end
                default: begin end
            endcase
        endfunction

        task body();
            ingress_hand_fixture fixture_source;
            edge_t raw;
            int trace, parsed, bound;
            string line;
            if (cfg.replay_path != "") begin
                trace = $fopen(cfg.replay_path, "r");
                if (trace == 0)
                    `uvm_fatal("REPLAY_OPEN", "Unable to open replay")
                while ($fgets(line, trace) != 0) begin
                    parsed = $sscanf(line, "%h", raw);
                    if (parsed != 1)
                        `uvm_fatal("REPLAY_FORMAT", "Invalid hexadecimal sample")
                    send(raw);
                end
                $fclose(trace);
                return;
            end
            if (cfg.scenario == "epoch") begin
                fixture_source = new(cfg.profile);
                repeat (16)
                    send(fixture_source.next_edge());
                fixture_source = new(cfg.profile);
                fixture_source.byte_salt = 8'had;
                repeat (21) begin
                    raw = fixture_source.next_edge();
                    raw.pre_edge += 16;
                    raw.settled_edge += 16;
                    send(raw);
                end
                return;
            end
            fixture_source = new(cfg.profile, cfg.scenario != "rotation",
                                 cfg.scenario inside {"defer", "isolated_defer", "arrival_defer", "prior_arrival_defer"},
                                 cfg.scenario != "cleanup",
                                 cfg.scenario == "arrival_defer" ? 7 :
                                 cfg.scenario == "prior_arrival_defer" ? 6 : 0);
            bound = cfg.scenario == "rotation" ? 21 : 15;
            if (cfg.fault == "nonempty")
                bound = 17;
            for (int i = 0; i < bound; i++) begin
                raw = fixture_source.next_edge();
                if (cfg.fault == "missing_sample" && i == 5)
                    continue;
                if (longint'(i) == cfg.alarm_edge)
                    corrupt(raw);
                send(raw);
                if (cfg.fault == "duplicate_sample" && i == 5)
                    send(raw);
            end
        endtask
    endclass

    `include "ingress_policy_witnesses.svh"
    `include "ingress_agents.svh"
    `include "ingress_e2e_agents.svh"
    `include "ingress_workloads.svh"
    `include "ingress_ecn_sequences.svh"
    `include "ingress_dynamic_sequences.svh"
    `include "ingress_admission_sequences.svh"
    `include "ingress_prefix_sequences.svh"
    `include "ingress_reset_sequences.svh"
    `include "ingress_overlap_sequences.svh"

    class ingress_test extends uvm_test;
        `uvm_component_utils(ingress_test)
        ingress_trace_agent agent;
        ingress_scoreboard scoreboard;
        ingress_checked_bins coverage;
        ingress_stream_agent live_agent;
        ingress_workload_counts workload_counts;
        ingress_test_config cfg;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void configure_fault();
            case (cfg.fault)
                "": begin end
                "mixed_edge", "duplicate_sample": begin cfg.expected_alarm = "EDGE_ASSOCIATION"; cfg.alarm_edge = 5; end
                "missing_sample": begin cfg.expected_alarm = "EDGE_ASSOCIATION"; cfg.alarm_edge = 6; end
                "wrong_prefix": begin cfg.expected_alarm = "ADMISSION_ORDER"; cfg.alarm_edge = 6; end
                "wrong_cursor": begin cfg.expected_alarm = "NEXT_CURSOR"; cfg.alarm_edge = 6; end
                "duplicate_rank", "disable_rank": begin cfg.expected_alarm = "RANK_FREE"; cfg.alarm_edge = 6; end
                "bypass": begin cfg.expected_alarm = "SERVICE"; cfg.alarm_edge = 5; end
                "bad_data": begin cfg.expected_alarm = "WRITE_BYTES"; cfg.alarm_edge = 14; end
                "bad_link": begin cfg.expected_alarm = "LINK_APPEND"; cfg.alarm_edge = 15; end
                "bad_mark": begin cfg.expected_alarm = "PUBLICATION"; cfg.alarm_edge = 16; end
                "bad_publish_time": begin cfg.expected_alarm = "PUBLICATION"; cfg.alarm_edge = 15; end
                "phantom_grant": begin cfg.expected_alarm = "WRITE_GRANT"; cfg.alarm_edge = 5; end
                "wrong_model_delta": begin cfg.expected_alarm = "SETTLED_POOL"; cfg.alarm_edge = 18; end
                "double_release": begin cfg.expected_alarm = "RETURN_OWNER"; cfg.alarm_edge = 19; end
                "status_reorder": begin cfg.expected_alarm = "STATUS_ORDER"; cfg.alarm_edge = 6; end
                "stale_reset": begin cfg.expected_alarm = "RESET_STALE_ACTION"; cfg.alarm_edge = 0; end
                "phantom_cleanup": begin cfg.expected_alarm = "CLEANUP_GRANT"; cfg.alarm_edge = 5; end
                "skip_cleanup": begin cfg.expected_alarm = "CLEANUP_GRANT"; cfg.alarm_edge = 7; end
                "late_cleanup": begin cfg.expected_alarm = "CLEANUP_ACTION"; cfg.alarm_edge = 7; end
                "nonempty": cfg.expected_alarm = "NONEMPTY_SHUTDOWN";
                default: `uvm_fatal("BAD_FAULT", cfg.fault)
            endcase
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            cfg = new;
            if (!uvm_config_db #(virtual ingress_trace_if)::get(this, "", "signals", cfg.signals))
                `uvm_fatal("NO_INTERFACE", "Raw edge interface is required")
            void'($value$plusargs("profile=%d", cfg.profile));
            void'($value$plusargs("scenario=%s", cfg.scenario));
            void'($value$plusargs("fault=%s", cfg.fault));
            void'($value$plusargs("workload=%s", cfg.workload_name));
            void'($value$plusargs("record=%s", cfg.save_path));
            void'($value$plusargs("replay=%s", cfg.replay_path));
            if (!(cfg.profile inside {PRIMARY, SMALL}))
                `uvm_fatal("PROFILE", "Use primary (0) or small (1)")
            if (!(cfg.scenario inside {"rotation", "cleanup", "defer", "epoch", "isolated_defer", "isolated_immediate",
                                       "arrival_defer", "prior_arrival_defer"}) ||
                (cfg.scenario == "defer" && cfg.profile != SMALL))
                `uvm_fatal("SCENARIO", cfg.scenario)
            if (cfg.workload_name != "") begin
                if (!(cfg.workload_name inside {"mixed", "scarcity", "malformed", "contention", "reset_reuse", "length_sweep",
                                                    "abort_cancel", "abort_commit", "closure_hazards",
                                                    "targeted_ecn_directed", "targeted_ecn_random",
                                                    "targeted_dynamic_directed", "targeted_dynamic_random",
                                                    "targeted_admission_directed", "targeted_admission_random",
                                                    "targeted_prefix_directed", "targeted_prefix_random",
                                                    "targeted_primary_prefix_directed", "targeted_primary_prefix_random",
                                                    "targeted_reset_directed", "targeted_reset_random",
                                                    "targeted_overlap_directed", "targeted_overlap_random"}))
                    `uvm_fatal("WORKLOAD", cfg.workload_name)
                cfg.active = 0;
                live_agent = ingress_stream_agent::type_id::create("streams", this);
                live_agent.cfg = new;
                live_agent.cfg.ports = cfg.profile == SMALL ? 2 : 4;
                live_agent.cfg.capacity = cfg.profile == SMALL ? 16 : 1024;
                live_agent.cfg.external_control = $test$plusargs("passive_control");
                workload_counts = ingress_workload_counts::type_id::create("counts", this);
            end
            configure_fault();
            agent = ingress_trace_agent::type_id::create("agent", this);
            agent.cfg = cfg;
            scoreboard = ingress_scoreboard::type_id::create("scoreboard", this);
            scoreboard.cfg = cfg;
            coverage = ingress_checked_bins::type_id::create("bins", this);
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            agent.monitor.samples.connect(scoreboard.analysis_export);
            scoreboard.checked.connect(coverage.analysis_export);
            if (workload_counts != null)
                scoreboard.checked.connect(workload_counts.analysis_export);
        endfunction

        task run_phase(uvm_phase phase);
            ingress_fixture_sequence sequence_driver;
            ingress_workload virtual_sequence;
            ingress_targeted_workload targeted;
            phase.raise_objection(this);
            if (live_agent != null) begin
                if (cfg.workload_name inside {"targeted_ecn_directed", "targeted_ecn_random"}) begin
                    ingress_ecn_sequence ecn_sequence = new;
                    targeted = ecn_sequence;
                end else if (cfg.workload_name inside {"targeted_dynamic_directed", "targeted_dynamic_random"}) begin
                    ingress_dynamic_sequence dynamic_sequence = new;
                    targeted = dynamic_sequence;
                end else if (cfg.workload_name inside {"targeted_admission_directed", "targeted_admission_random"}) begin
                    ingress_admission_sequence admission_sequence = new;
                    targeted = admission_sequence;
                end else if (cfg.workload_name inside {"targeted_prefix_directed", "targeted_prefix_random",
                                                    "targeted_primary_prefix_directed", "targeted_primary_prefix_random"}) begin
                    ingress_prefix_sequence prefix_sequence = new;
                    targeted = prefix_sequence;
                end else if (cfg.workload_name inside {"targeted_reset_directed", "targeted_reset_random"}) begin
                    ingress_reset_sequence reset_sequence = new;
                    targeted = reset_sequence;
                end else if (cfg.workload_name inside {"targeted_overlap_directed", "targeted_overlap_random"}) begin
                    ingress_overlap_sequence overlap_sequence = new;
                    targeted = overlap_sequence;
                end
                if (targeted != null) begin
                    targeted.observed = cfg.signals;
                    virtual_sequence = targeted;
                end else
                    virtual_sequence = new;
                virtual_sequence.ports = cfg.profile == SMALL ? 2 : 4;
                virtual_sequence.capacity = cfg.profile == SMALL ? 16 : 1024;
                virtual_sequence.max_frame = cfg.profile == SMALL ? 192 : 1536;
                virtual_sequence.workload_name = cfg.workload_name;
                virtual_sequence.start(live_agent.control);
                scoreboard.verify();
                if (cfg.workload_name == "length_sweep")
                    workload_counts.verify_length_sweep(virtual_sequence.max_frame);
                else if (cfg.workload_name inside {"abort_cancel", "abort_commit"})
                    workload_counts.verify_abort_prefix(cfg.workload_name == "abort_cancel");
                else
                    workload_counts.verify(virtual_sequence.active_budget, scoreboard.oracle.canceled_statuses);
                `uvm_info("TM18_WORKLOAD_PASS", "Checked live workload drained", UVM_NONE)
                phase.drop_objection(this);
                return;
            end
            if (cfg.expected_alarm == "" && cfg.scenario == "rotation")
                ingress_policy_witnesses::run(cfg.profile);
            sequence_driver = new;
            sequence_driver.cfg = cfg;
            sequence_driver.start(agent.sequencer);
            scoreboard.verify();
            if (cfg.expected_alarm == "")
                coverage.verify(cfg);
            `uvm_info("TM18_FIXTURE_PASS", "Checked fixture completed", UVM_NONE)
            phase.drop_objection(this);
        endtask
    endclass
endpackage
