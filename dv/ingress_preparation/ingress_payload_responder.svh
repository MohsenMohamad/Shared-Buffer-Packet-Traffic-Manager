    // Caller RAM and link memory. Nothing in this boundary models TX slots,
    // availability, ordering, offers or arbitration.
    class ingress_payload_responder;
        int latency;
        logic [511:0] words[CELLS];
        int unsigned successor[CELLS];
        logic [511:0] response_pipeline[2];

        function new(int latency);
            if (!(latency inside {1, 2}))
                $fatal(1, "Unsupported payload read latency %0d", latency);
            this.latency = latency;
        endfunction

        function logic [511:0] advance();
            logic [511:0] due;
            due = response_pipeline[latency-1];
            response_pipeline[1] = response_pipeline[0];
            // Without a new issue the bus value is irrelevant.
            return due;
        endfunction

        function lookup_t lookup(bit enabled, int unsigned address);
            return enabled ? lookup_t'{1, address, successor[address]} : lookup_t'('0);
        endfunction

        function void commit(write_t write_pin, append_t append_pin,
                             bit issue_read, int unsigned read_address);
            if (issue_read) begin
                if (write_pin.present && write_pin.address == read_address)
                    $fatal(1, "Payload caller observed an overlapping read and write address");
                response_pipeline[0] = words[read_address];
            end
            if (write_pin.present)
                words[write_pin.address] = write_pin.data;
            if (append_pin.present)
                successor[append_pin.predecessor] = append_pin.successor;
        endfunction
    endclass
