    import ingress_responder_pins_pkg::*;
    `include "ingress_payload_responder.svh"

    virtual class responder_model #(type Request = bit, type Response = bit);
        pure virtual function Response prepare(bit rst_n, Request request);
        pure virtual function void commit(bit rst_n, Request request, Response response);
        pure virtual function void reset();
        pure virtual function Response reset_pins(Response previous);
    endclass

    class pool_pin_responder extends responder_model #(pool_request_t, pool_response_t);
        ingress_live_fixture_pkg::ingress_pool_responder model;
        int ports, cells, descriptors;
        bit ready;

        function new(int profile);
            ports = profile == SMALL ? 2 : 4;
            cells = profile == SMALL ? 16 : 1024;
            descriptors = profile == SMALL ? 8 : 256;
            reset();
        endfunction

        virtual function void reset();
            model = new(cells, descriptors);
            ready = 0;
        endfunction

        virtual function pool_response_t reset_pins(pool_response_t previous);
            return '0;
        endfunction

        virtual function pool_response_t prepare(bit rst_n, pool_request_t request);
            pool_response_t response;
            int address;
            if (!rst_n || !request.initialized)
                return '0;
            if (!ready) begin
                model.initialize();
                ready = 1;
            end
            response.old_pool = model.counts;
            model.offer_old_ranks(ports, response.rank_valid, response.rank_id);
            address = model.old_write_address();
            response.write_accept = request.write_offer && address >= 0;
            if (response.write_accept)
                response.write_id = int'(address);
            return response;
        endfunction

        virtual function void commit(bit rst_n, pool_request_t request, pool_response_t response);
            int rank, allocated;
            if (!rst_n || !request.initialized)
                return;
            if (response.write_accept) begin
                allocated = model.allocate_write();
                if (allocated != int'(response.write_id))
                    $fatal(1, "Pool commit did not take the advertised old-free cell");
            end
            for (int lane = 0; lane < ports; lane++) begin
                if (request.reserves[lane].present) begin
                    reservation_t reserved;
                    reserved = request.reserves[lane];
                    if (!response.rank_valid[rank] || reserved.descriptor != int'(response.rank_id[rank]))
                        $fatal(1, "Reservation does not select the next advertised old-free rank");
                    model.reserve(int'(reserved.descriptor), int'(reserved.qid), int'(reserved.cells));
                    rank++;
                end
            end
            for (int lane = 0; lane <= ports; lane++) begin
                return_t released;
                released = request.releases[lane];
                if (released.present && released.has_cell)
                    model.release_cell(int'(released.cell_id), int'(released.qid), lane == ports);
                if (released.present && released.done)
                    model.finish_descriptor(int'(released.descriptor), int'(released.qid),
                                            lane == ports ? int'(released.released) : 0);
            end
        endfunction
    endclass

    class payload_pin_responder extends responder_model #(payload_request_t, payload_response_t);
        ingress_payload_responder model;

        function new(int latency);
            model = new(latency);
        endfunction

        // The physical memory and registered bus responses survive local reset.
        virtual function void reset();
        endfunction

        virtual function payload_response_t reset_pins(payload_response_t previous);
            previous.tx_lookup = '0;
            previous.abort_lookup = '0;
            return previous;
        endfunction

        virtual function payload_response_t prepare(bit rst_n, payload_request_t request);
            payload_response_t response;
            response.read_data = model.advance();
            response.tx_lookup = model.lookup(rst_n && request.tx_enable, request.tx_address);
            response.abort_lookup = model.lookup(rst_n && request.abort_enable, request.abort_address);
            return response;
        endfunction

        virtual function void commit(bit rst_n, payload_request_t request, payload_response_t response);
            if (rst_n)
                model.commit(request.write_cmd, request.link_append, request.read_enable, request.read_address);
        endfunction
    endclass

    class responder_config #(type Request = bit, type Response = bit) extends uvm_object;
        virtual ingress_responder_if #(Request, Response) signals;
        responder_model #(Request, Response) model;
        uvm_active_passive_enum mode;

        function new(string name = "responder_config");
            super.new(name);
        endfunction
    endclass

    class responder_observation #(type Request = bit, type Response = bit) extends uvm_sequence_item;
        typedef struct packed {
            bit rst_n;
            int unsigned sequence_id;
            Request request;
            Response response;
        } sample_t;
        sample_t sampled;

        function new(string name = "responder_observation");
            super.new(name);
        endfunction
    endclass

    // A reactive driver is sequenced by the caller's request/commit clock.
    // No stimulus or expected-value transaction enters the monitor.
    class responder_driver #(type Request = bit, type Response = bit) extends uvm_component;
        responder_config #(Request, Response) cfg;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            fork
                forever begin
                    @(cfg.signals.prepare_id);
                    cfg.signals.active_response = cfg.model.prepare(cfg.signals.rst_n, cfg.signals.request);
                    cfg.signals.answered_id = cfg.signals.prepare_id;
                end
                forever begin
                    @(posedge cfg.signals.clk);
                    if (cfg.signals.answered_id != cfg.signals.prepare_id)
                        $fatal(1, "Caller sampled an unprepared responder phase");
                    cfg.model.commit(cfg.signals.rst_n, cfg.signals.request, cfg.signals.response);
                end
                forever begin
                    @(negedge cfg.signals.rst_n);
                    cfg.model.reset();
                    cfg.signals.active_response = cfg.model.reset_pins(cfg.signals.active_response);
                end
            join
        endtask
    endclass

    class responder_monitor #(type Request = bit, type Response = bit) extends uvm_monitor;
        responder_config #(Request, Response) cfg;
        uvm_analysis_port #(responder_observation #(Request, Response)) samples;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            samples = new("samples", this);
        endfunction

        task run_phase(uvm_phase phase);
            forever begin
                responder_observation #(Request, Response) item;
                @(posedge cfg.signals.clk);
                item = new;
                item.sampled = '{cfg.signals.rst_n, cfg.signals.prepare_id,
                                 cfg.signals.request, cfg.signals.response};
                samples.write(item);
            end
        endtask
    endclass

    class responder_agent #(type Request = bit, type Response = bit) extends uvm_agent;
        responder_config #(Request, Response) cfg;
        responder_monitor #(Request, Response) monitor;
        responder_driver #(Request, Response) driver;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            is_active = cfg.mode;
            monitor = new("monitor", this);
            monitor.cfg = cfg;
            if (is_active == UVM_ACTIVE) begin
                if (cfg.model == null)
                    $fatal(1, "An active responder requires its own model");
                driver = new("driver", this);
                driver.cfg = cfg;
            end
        endfunction
    endclass

    class responder_capture #(type Request = bit, type Response = bit)
        extends uvm_subscriber #(responder_observation #(Request, Response));
        typedef responder_observation #(Request, Response) observation;
        observation::sample_t rows[$];

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        virtual function void write(observation item);
            rows.push_back(item.sampled);
        endfunction
    endclass
