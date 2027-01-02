package ingress_candidate_test_pkg;
    import uvm_pkg::*;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;
    import ingress_e2e_pkg::*;
    import ingress_uvm_pkg::*;
    import ingress_transport_pkg::*;
    `include "uvm_macros.svh"

    `include "ingress_performance.svh"
    `include "ingress_abort_overlap.svh"
    `include "ingress_transport.svh"
    `include "ingress_production_sequences.svh"
    `include "ingress_production_bins.svh"

    class ingress_candidate_scoreboard extends ingress_scoreboard;
        virtual ingress_stream_if stream_sample;
        int clean_trace;
        int censored_trace;
        int older_final_writes_during_drain;
        int older_final_writes_during_younger_abort[PORTS];

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void start_of_simulation_phase(uvm_phase phase);
            string clean_path, censored_path;
            super.start_of_simulation_phase(phase);
            if (cfg.expected_alarm != "") begin
                if (!$value$plusargs("mutation_clean=%s", clean_path))
                    `uvm_fatal("MUTATION_CONTROL", "Missing passing clean observation trace")
                clean_trace = $fopen(clean_path, "r");
                if (clean_trace == 0)
                    `uvm_fatal("MUTATION_CONTROL", "Cannot read clean observations")
                if ($value$plusargs("mutation_censored_trace=%s", censored_path)) begin
                    censored_trace = $fopen(censored_path, "r");
                    if (censored_trace == 0)
                        `uvm_fatal("MUTATION_CENSOR_CONTROL", "Cannot read the original mutated observations")
                end
            end
        endfunction

        virtual function void write(sampled_edge item);
            string line;
            edge_t clean, current, censored;
            int write_lane;
            current = item.record;
            if (censored_trace != 0) begin
                if ($fgets(line, censored_trace) == 0) begin
                    if (current.pre_edge != cfg.alarm_edge)
                        `uvm_fatal("MUTATION_CENSOR_CONTROL", "The original mutated trace ends before the trigger")
                end else if ($sscanf(line, "%h", censored) != 1 || censored !== current)
                    `uvm_fatal("MUTATION_CENSOR_CONTROL", "Suppressed assertion changed the sampled mutation trace")
            end
            if (clean_trace != 0) begin
                if ($fgets(line, clean_trace) == 0 || $sscanf(line, "%h", clean) != 1 ||
                    {clean.pre_edge, clean.offered, clean.policy, clean.rst_n, clean.run_enable,
                     clean.reset_assertion} !==
                    {current.pre_edge, current.offered, current.policy, current.rst_n, current.run_enable,
                     current.reset_assertion})
                    `uvm_fatal("MUTATION_STIMULUS", "Public ingress stimulus differs before the intended detector")
            end
            super.write(item);
            if (!matched_alarm && stream_sample != null && current.rst_n && current.settled.running &&
                stream_sample.drained && !oracle.idle()) begin
                if (cfg.expected_alarm != "SHUTDOWN_ACCOUNTING" || current.pre_edge != cfg.alarm_edge)
                    `uvm_fatal("SHUTDOWN_ACCOUNTING", $sformatf("Idle with live ownership at edge %0d", current.pre_edge))
                oracle.check(0, "SHUTDOWN_ACCOUNTING");
                matched_alarm = 1;
            end
            write_lane = int'(current.write_grant.ingress_port);
            if (current.write_accept && current.write_grant.final_cell &&
                current.old.draining[write_lane] && current.discard[write_lane] && current.pop[write_lane])
                older_final_writes_during_drain++;
            if (current.write_accept && current.write_grant.final_cell && current.abort_mark[write_lane].present &&
                current.write_grant.descriptor != current.abort_mark[write_lane].descriptor)
                older_final_writes_during_younger_abort[write_lane]++;
            if (matched_alarm && clean_trace != 0 && cfg.expected_alarm != "" &&
                oracle.alarm == cfg.expected_alarm && current.pre_edge == cfg.alarm_edge &&
                uvm_report_server::get_server().get_severity_count(UVM_FATAL) == 0) begin
                $fclose(clean_trace);
                if (censored_trace != 0)
                    $fclose(censored_trace);
                if (trace_file != 0)
                    $fclose(trace_file);
                `uvm_info("TM20_MUTATION_DETECTED",
                          $sformatf("%s edge=%0d", cfg.expected_alarm, cfg.alarm_edge), UVM_NONE)
                $finish;
            end
        endfunction
    endclass

    class ingress_candidate_test extends uvm_test;
        `uvm_component_utils(ingress_candidate_test)

        ingress_test_config cfg;
        ingress_stream_agent streams;
        ingress_sampler sampler;
        ingress_candidate_scoreboard scoreboard;
        ingress_workload_counts counts;
        ingress_production_bins observed_bins;
        string coverage_path;
        ingress_packet_monitor packet_monitor;
        ingress_transport_checker packet_checker;
        ingress_performance_observer performance;
        bit component_boundary;
        int active_edges = 8192;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            cfg = new;
            cfg.active = 0;
            if (!uvm_config_db #(int)::get(this, "", "profile", cfg.profile) ||
                !uvm_config_db #(virtual ingress_trace_if)::get(this, "", "signals", cfg.signals))
                `uvm_fatal("PRODUCTION_PINS", "Set the production observation interface and profile")
            if (!$value$plusargs("workload=%s", cfg.workload_name) ||
                (targeted_ingress(cfg.workload_name) == null &&
                 !(cfg.workload_name inside {"mixed", "scarcity", "contention", "malformed",
                                            "reset_reuse", "length_sweep", "perf01-60",
                                            "perf01-65", "perf01-1536", "perf01-mixed",
                                            "abort_overlap", "abort_neighbor",
                                            "rejected_drain_overlap", "rejected_drain_neighbor",
                                            "perf-offset", "perf-independent", "perf-rotate", "perf-stall",
                                            "perf-incast-short", "perf-incast-long", "perf-queue-shape",
                                            "perf-port-shape", "perf-dual-shape", "perf-held-final",
                                            "perf-beat130", "perf-small-max", "closure_hazards"})))
                `uvm_fatal("WORKLOAD", "Select a registered production workload")
            if (!$value$plusargs("record=%s", cfg.save_path))
                `uvm_fatal("RECORD", "Set the production observation trace path")
            void'($value$plusargs("replay=%s", cfg.replay_path));
            void'($value$plusargs("active_edges=%d", active_edges));
            if ($value$plusargs("mutation_detector=%s", cfg.expected_alarm) &&
                !$value$plusargs("mutation_edge=%d", cfg.alarm_edge))
                `uvm_fatal("MUTATION_EDGE", "An expected detector requires the frozen edge")
            if (active_edges <= 0)
                `uvm_fatal("WORKLOAD", "Production work requires a positive cycle budget")

            streams = ingress_stream_agent::type_id::create("streams", this);
            streams.cfg = new;
            streams.cfg.ports = cfg.profile == SMALL ? 2 : 4;
            streams.cfg.capacity = cfg.profile == SMALL ? 16 : 1024;
            sampler = ingress_sampler::type_id::create("sampler", this);
            sampler.cfg = cfg;
            scoreboard = new("scoreboard", this);
            scoreboard.cfg = cfg;
            counts = ingress_workload_counts::type_id::create("counts", this);
            if ($value$plusargs("functional_record=%s", coverage_path)) begin
                observed_bins = new("observed_bins", this);
                observed_bins.ports = streams.cfg.ports;
            end
            void'(uvm_config_db #(bit)::get(this, "", "component_boundary", component_boundary));
            if (observed_bins != null &&
                (!uvm_config_db #(virtual ingress_packet_observe_if)::get(this, "", "packet_pins", observed_bins.packets) ||
                 !uvm_config_db #(virtual ingress_transport_if)::get(this, "", "transport", observed_bins.transport)))
                `uvm_fatal("PRODUCTION_COVERAGE", "Missing production boundary observations")
            if (!component_boundary) begin
                if (!uvm_config_db #(virtual ingress_stream_if)::get(this, "", "streams", scoreboard.stream_sample))
                    `uvm_fatal("SHUTDOWN_ACCOUNTING", "Missing physical idle observation")
                packet_monitor = ingress_packet_monitor::type_id::create("packet_monitor", this);
                packet_checker = new("packet_checker", this);
            end
            if (cfg.workload_name.substr(0, 3) == "perf") begin
                if (component_boundary)
                    `uvm_fatal("PERFORMANCE_CONFIG", "Performance requires the composed datapath")
                performance = new("performance", this);
                performance.workload = cfg.workload_name;
                performance.ports = streams.cfg.ports;
                if (!uvm_config_db #(virtual ingress_schedule_if)::get(this, "", "schedule", performance.schedule))
                    `uvm_fatal("PERFORMANCE_CONFIG", "Missing observed scheduler policy")
            end
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            sampler.samples.connect(scoreboard.analysis_export);
            scoreboard.checked.connect(counts.analysis_export);
            if (observed_bins != null)
                scoreboard.checked.connect(observed_bins.analysis_export);
            if (packet_monitor != null)
                packet_monitor.observations.connect(packet_checker.analysis_export);
            if (performance != null)
                packet_monitor.observations.connect(performance.analysis_export);
        endfunction

        task run_phase(uvm_phase phase);
            ingress_workload workload;
            ingress_targeted_workload targeted;
            bit quiet_neighbor, mutation_neighbor;
            quiet_neighbor = cfg.workload_name inside {"mutation_idle_disabled", "mutation_idle_run", "mutation_reject_only"};
            mutation_neighbor = quiet_neighbor || cfg.workload_name == "mutation_cursor_last";
            phase.raise_objection(this);
            targeted = targeted_ingress(cfg.workload_name);
            if (performance != null) begin
                ingress_performance_workload aligned = new;
                if (!uvm_config_db #(virtual ingress_packet_observe_if)::get(this, "", "packet_pins", aligned.sink_samples))
                    `uvm_fatal("PERFORMANCE_CONFIG", "Missing sampled sink transfers")
                workload = aligned;
            end else if (cfg.workload_name inside {"abort_overlap", "abort_neighbor"}) begin
                ingress_abort_overlap witness = new;
                workload = witness;
            end else if (cfg.workload_name inside {"rejected_drain_overlap", "rejected_drain_neighbor"}) begin
                ingress_rejected_drain_overlap witness = new;
                workload = witness;
            end else if (targeted != null) begin
                targeted.observed = cfg.signals;
                if (cfg.workload_name inside {"publication_singleton", "three_link_overlap"}) begin
                    ingress_composition_overlaps composition;
                    if (observed_bins == null || !$cast(composition, targeted))
                        `uvm_fatal("COMPOSITION_OVERLAP", "The sequence requires observed production events")
                    composition.component_responder = component_boundary;
                    composition.physical_sink = observed_bins.packets;
                end
                if (cfg.workload_name == "native_configuration") begin
                    ingress_native_configuration configuration;
                    if (component_boundary || !$cast(configuration, targeted) ||
                        !uvm_config_db #(virtual ingress_schedule_if)::get(this, "", "schedule", configuration.schedule))
                        `uvm_fatal("NATIVE_CONFIG", "The native configuration sweep requires production scheduling")
                end
                if (cfg.workload_name == "reset_transport_reuse") begin
                    ingress_reset_transport_reuse reset_sequence;
                    if (component_boundary || observed_bins == null || !$cast(reset_sequence, targeted))
                        `uvm_fatal("RESET_TRANSPORT_REUSE", "The sequence requires real packet and transport observations")
                    reset_sequence.transport = observed_bins.transport;
                    reset_sequence.physical_sink = observed_bins.packets;
                end
                if (cfg.workload_name == "staging_geometry" && !component_boundary) begin
                    ingress_staging_geometry geometry;
                    if (observed_bins == null || !$cast(geometry, targeted))
                        `uvm_fatal("STAGING_GEOMETRY", "The composed witness requires physical port observations")
                    geometry.transport = observed_bins.transport;
                    geometry.physical_sink = observed_bins.packets;
                end
                if (!component_boundary &&
                    (cfg.workload_name inside {"admission_boundaries", "targeted_ecn_directed", "targeted_ecn_random",
                                               "targeted_admission_directed", "targeted_admission_random",
                                               "targeted_prefix_directed", "targeted_prefix_random",
                                               "targeted_primary_prefix_directed", "targeted_primary_prefix_random",
                                               "targeted_dynamic_directed", "targeted_dynamic_random",
                                               "targeted_reset_directed", "targeted_reset_random",
                                               "targeted_overlap_directed", "targeted_overlap_random"}) &&
                    !uvm_config_db #(virtual ingress_packet_observe_if)::get(
                        this, "", "packet_pins", targeted.physical_sink))
                    `uvm_fatal("TARGETED_RETURN", "Missing physical egress observation")
                workload = targeted;
            end else if (cfg.workload_name == "reset_reuse") begin
                ingress_production_workload traffic = new;
                workload = traffic;
            end else
                workload = ingress_workload::type_id::create("traffic");
            workload.ports = streams.cfg.ports;
            workload.capacity = streams.cfg.capacity;
            workload.max_frame = cfg.profile == SMALL ? 192 : 1536;
            workload.workload_name = cfg.workload_name;
            workload.active_budget = active_edges;
            workload.start(streams.control);
            scoreboard.verify();
            if (packet_checker != null)
                packet_checker.verify(!quiet_neighbor);
            if (mutation_neighbor) begin
                int expected_frames = cfg.workload_name inside {"mutation_reject_only", "mutation_cursor_last"} ? 1 : 0;
                if (counts.frames != expected_frames || counts.statuses != expected_frames || counts.aborts != 0 ||
                    counts.grants != int'(!quiet_neighbor) ||
                    counts.rejects != int'(cfg.workload_name == "mutation_reject_only") ||
                    (packet_checker != null && packet_checker.reference.delivered_packets != int'(!quiet_neighbor)))
                    `uvm_fatal("MUTATION_NEIGHBOR", "Legal neighbor did not produce its required outcomes")
            end else if (cfg.workload_name inside {"admission_rank_hole", "admission_precedence"}) begin
                if (counts.frames != 2 || counts.statuses != 2 || counts.grants != 1 ||
                    counts.rejects != 1 || counts.aborts != 0 ||
                    (packet_checker != null && packet_checker.reference.delivered_packets != 1))
                    `uvm_fatal("ADMISSION_RANK_HOLE", "The leading rejection and trailing grant did not drain exactly")
            end else if (cfg.workload_name == "native_configuration") begin
                int expected_frames = workload.ports * CLASS_COUNT;
                if (counts.frames != expected_frames || counts.grants != expected_frames ||
                    counts.statuses != expected_frames || counts.aborts != 0 || counts.rejects != 0 ||
                    packet_checker.reference.delivered_packets != expected_frames)
                    `uvm_fatal("NATIVE_CONFIG", "Every configured queue must deliver its checked frame")
            end else if (cfg.workload_name == "length_sweep")
                counts.verify_length_sweep(workload.max_frame);
            else if (cfg.workload_name == "multicell_release") begin
                if (counts.frames != 2 || counts.grants != 2 || counts.aborts != 1 || counts.statuses != 2 ||
                    (packet_checker != null && packet_checker.reference.delivered_packets != 1))
                    `uvm_fatal("MULTICELL_RELEASE", "The aborted frame and good successor did not drain exactly")
            end else if (cfg.workload_name inside {"abort_overlap", "abort_neighbor"}) begin
                if (counts.frames != 2 || counts.grants != 2 || counts.aborts != 1 ||
                    counts.statuses != 2 ||
                    (packet_checker != null && packet_checker.reference.delivered_packets != 1))
                    `uvm_fatal("ABORT_WITNESS_COUNT", "Incorrect abort/successor accounting")
                if ((counts.abort_prefix_commit + counts.abort_prefix_cancel != 0) !=
                    (cfg.workload_name == "abort_overlap"))
                    `uvm_fatal("ABORT_PREFIX_TRIGGER", "Write and abort did not occur as selected")
            end else if (cfg.workload_name == "status_metadata_reuse") begin
                int rejected = 3 * RX_DISPOSITION_DEPTH * workload.ports;
                if (counts.rejects != rejected || counts.grants != workload.ports || counts.aborts != 0 ||
                    counts.statuses != rejected + workload.ports ||
                    (packet_checker != null && packet_checker.reference.delivered_packets != workload.ports))
                    `uvm_fatal("STATUS_METADATA_REUSE", "Raw rejected headers or their legal successors were lost")
            end else if (cfg.workload_name inside {"publication_singleton", "three_link_overlap"}) begin
                string required_hit = cfg.workload_name == "publication_singleton" ?
                    "WRITE-PUBLISH-RETURN/publication_with_old_singleton_pop" :
                    "WRITE-PUBLISH-RETURN/append_with_distinct_tx_and_abort_lookup";
                if (!observed_bins.found.exists(required_hit))
                    `uvm_fatal("COMPOSITION_OVERLAP", $sformatf("The checked production trace missed %s", required_hit))
                `uvm_info("COMPOSITION_OVERLAP", required_hit, UVM_LOW)
            end else if (cfg.workload_name inside {"status_depth_pressure", "status_full_pressure"}) begin
                int expected = workload.ports + RX_DISPOSITION_DEPTH;
                if (counts.frames != expected || counts.grants != workload.ports ||
                    counts.statuses != expected || counts.rejects != RX_DISPOSITION_DEPTH || counts.aborts != 0 ||
                    (packet_checker != null && packet_checker.reference.delivered_packets != workload.ports))
                    `uvm_fatal("STATUS_DEPTH_PRESSURE", "The older frames and younger rejects did not drain exactly")
            end else if (cfg.workload_name == "format_lifetime") begin
                ingress_format_lifetime sequence_result;
                if (!$cast(sequence_result, targeted))
                    `uvm_fatal("FORMAT_LIFETIME", "Missing targeted framing sequence result")
                if (sequence_result.expected_aborts != 72 || counts.frames != 73 ||
                    counts.grants != 73 || counts.statuses != 73 || counts.rejects != 0 || counts.aborts != 72 ||
                    (packet_checker != null && packet_checker.reference.delivered_packets != 1))
                    `uvm_fatal("FORMAT_LIFETIME", "Framing phases and the good successor did not drain exactly")
            end else if (cfg.workload_name inside {"older_write_younger_abort", "older_write_younger_neighbor"}) begin
                int expected_aborts = cfg.workload_name == "older_write_younger_abort" ? workload.ports : 0;
                int expected_deliveries = 2 * workload.ports - expected_aborts;
                if (counts.frames != 2 * workload.ports || counts.grants != counts.frames ||
                    counts.aborts != expected_aborts || counts.statuses != counts.frames ||
                    (packet_checker != null && packet_checker.reference.delivered_packets != expected_deliveries))
                    `uvm_fatal("OLDER_WRITE_COUNTS", "Younger abort or older delivery accounting did not match")
                for (int lane = 0; lane < workload.ports; lane++)
                    if (scoreboard.older_final_writes_during_younger_abort[lane] != int'(expected_aborts != 0))
                        `uvm_fatal("OLDER_WRITE_OVERLAP", $sformatf("Expected overlap absent or duplicated on lane %0d", lane))
            end else if (cfg.workload_name inside {"rejected_drain_overlap", "rejected_drain_neighbor"}) begin
                if (counts.frames != 3 || counts.grants != 2 || counts.rejects != 1 ||
                    counts.aborts != 0 || counts.statuses != 3 ||
                    (packet_checker != null && packet_checker.reference.delivered_packets != 2))
                    `uvm_fatal("REJECTED_DRAIN_COUNT", "Incorrect rejected-drain witness accounting")
                if (scoreboard.older_final_writes_during_drain != int'(cfg.workload_name == "rejected_drain_overlap"))
                    `uvm_fatal("REJECTED_DRAIN_TRIGGER", "Older final write and rejected drain did not occur as selected")
            end else
                counts.verify(workload.active_budget, scoreboard.oracle.canceled_statuses);
            if (performance != null)
                performance.verify();
            if ((packet_checker != null && (packet_checker.reference.finish() != "" ||
                (!quiet_neighbor && packet_checker.reference.delivered_packets == 0))) ||
                uvm_report_server::get_server().get_severity_count(UVM_ERROR) != 0)
                `uvm_fatal("PACKET_CHECKS", "Production packet checking did not complete successfully")
            if (observed_bins != null)
                observed_bins.report(coverage_path);
            `uvm_info("TM20_PRODUCTION_PASS",
                      $sformatf("checked=%0d delivered=%0d",
                                scoreboard.observed, packet_checker != null ?
                                packet_checker.reference.delivered_packets : 0), UVM_NONE)
            phase.drop_objection(this);
        endtask
    endclass
endpackage
