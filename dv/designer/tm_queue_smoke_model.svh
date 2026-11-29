class queue_model;
    publication_t fifo[N_Q][$];
    publication_t transmitting[N_DESC];

    function void reset();
        foreach (fifo[q])
            fifo[q].delete();
        transmitting = '{default: '0};
    endfunction

    function bit empty();
        foreach (fifo[q])
            if (fifo[q].size() != 0)
                return 0;
        foreach (transmitting[d])
            if (transmitting[d].present)
                return 0;
        return 1;
    endfunction

    function void check_fresh(publication_t frame);
        if (transmitting[frame.owner.desc].present)
            `uvm_fatal("MODEL_REUSE", "Publication used a descriptor still owned by TX")
        foreach (fifo[q])
            foreach (fifo[q][index])
                if (fifo[q][index].owner.desc == frame.owner.desc)
                    `uvm_fatal("MODEL_REUSE", "Publication used a descriptor still in a queue")
    endfunction

    function void advance(drive_t pins, output frames_t expected, output bit [N_TX-1:0] refill);
        expected = '0;
        refill = '0;
        if (!pins.rst_n) begin
            reset();
            return;
        end

        if (pins.publication.present)
            check_fresh(pins.publication);
        foreach (pins.retire[e]) begin
            if (!pins.retire[e].present)
                continue;
            if (transmitting[pins.retire[e].owner.desc] !== pins.retire[e])
                `uvm_fatal("MODEL_RETIRE", "Retirement must match a previously bound frame")
            transmitting[pins.retire[e].owner.desc] = '0;
        end

        foreach (pins.select_head[e]) begin
            int q = e * N_CLASS + int'(pins.select_head[e].traffic_class);
            if (!pins.select_head[e].present || fifo[q].size() == 0)
                continue;
            refill[e] = fifo[q].size() > 1;
            expected[e] = fifo[q].pop_front();
            transmitting[expected[e].owner.desc] = expected[e];
        end
        if (pins.publication.present)
            fifo[pins.publication.owner.qid].push_back(pins.publication);
    endfunction
endclass
