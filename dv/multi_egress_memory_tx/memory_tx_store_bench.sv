module memory_tx_store_bench #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_payload_ports.svh"
`undef TM_MULTI_ANSI_TYPES
    localparam int LATENCY = MEM_RD_LATENCY
) ();
    bit clk = 1;
    always #5 clk = !clk;
    bit local_reset_n;
    payload_read_t read_intent, read_pins;
    payload_write_t write_intent, write_pins;
    cell_payload_t actual, image[N_CELL];
    cell_payload_t calendar[2];
    bit [1:0] due;
    bit [N_CELL-1:0] initialized, sampled_addresses;
    int comparisons, edge_id;
    bit concurrent_same_bank, concurrent_other_bank_same_row, consecutive_alternating, bubble;
    payload_read_t previous_read;

    assign read_pins = local_reset_n ? read_intent : '0;
    assign write_pins = local_reset_n ? write_intent : '0;
    tm_payload_store #(.PROFILE(PROFILE), .MEM_RD_LATENCY(LATENCY)) store (
        .clk, .read_command(read_pins), .write_command(write_pins), .read_data(actual)
    );

    always @(posedge clk) begin
        if (due[LATENCY-1]) begin
            comparisons++;
            if (actual !== calendar[LATENCY-1]) begin
                string detector;
                if ($value$plusargs("TX_PLANT_DETECTOR=%s", detector) && detector == "STORE_READ_DATA") begin
                    $display("MEMORY_TX_RTL_MUTATION_PASS detector=STORE_READ_DATA edge=%0d", edge_id);
                    $finish;
                end else $fatal(1, "STORE_READ_DATA edge=%0d expected=%h observed=%h",
                                edge_id, calendar[LATENCY-1], actual);
            end
        end
        due[1] = due[0];
        due[0] = read_pins.enable;
        calendar[1] = calendar[0];
        if (read_pins.enable) begin
            if (!initialized[read_pins.address]) $fatal(1, "STORE_UNINITIALIZED_STIMULUS");
            calendar[0] = image[read_pins.address];
            sampled_addresses[read_pins.address] = 1;
            consecutive_alternating |= previous_read.enable &&
                previous_read.address[0] != read_pins.address[0];
        end else bubble |= previous_read.enable;
        if (write_pins.enable && read_pins.enable) begin
            if (read_pins.address == write_pins.address) $fatal(1, "STORE_COLLISION_STIMULUS");
            concurrent_same_bank |= read_pins.address[0] == write_pins.address[0];
            concurrent_other_bank_same_row |= (read_pins.address >> 1) == (write_pins.address >> 1);
        end
        if (write_pins.enable) begin
            image[write_pins.address] = write_pins.data;
            initialized[write_pins.address] = 1;
        end
        previous_read = read_pins;
        edge_id++;
    end

    task automatic command(int read_address = -1, int write_address = -1, cell_payload_t data = '0);
        @(negedge clk);
        read_intent = '{read_address >= 0, cell_id_t'(read_address)};
        write_intent = '{write_address >= 0, cell_id_t'(write_address), data};
        @(posedge clk);
        #1;
    endtask

    function automatic cell_payload_t address_pattern(int address);
        cell_payload_t result;
        for (int word = 0; word < CELL_W / 16; word++)
            result[word*16 +: 16] = 16'((address * 29) ^ (word * 403) ^ 'h9bd1);
        return result;
    endfunction

    initial begin
        repeat (2) command();
        local_reset_n = 1;
        if ($test$plusargs("TX_STORE_PLANT_WITNESS")) begin
            command(-1, 0, address_pattern(0));
            command(-1, 1, address_pattern(1));
            command($test$plusargs("TX_PLANT_NEIGHBOR") ? 0 : 1);
            repeat (LATENCY+1) command();
            if (comparisons != 1) $fatal(1, "STORE_PLANT_NO_READ");
            $display("MEMORY_TX_STORE_PASS");
            $finish;
        end else begin
            for (int address = 0; address < N_CELL; address++)
                command(-1, address, address_pattern(address));
            for (int address = 0; address < N_CELL; address++)
                command(address, address ^ 1, ~address_pattern(address ^ 1));
            command();
            for (int address = N_CELL-1; address >= 0; address--)
                command(address, address ^ 2, address_pattern(address ^ 2));

            for (int bit_index = 0; bit_index < CELL_W; bit_index++) begin
                command(-1, 0, cell_payload_t'(1) << bit_index);
                command(-1, N_CELL-1, ~(cell_payload_t'(1) << bit_index));
                command(0);
                command(N_CELL-1);
            end

            // The store has no reset port. Preserve array contents while the
            // component gates its physical commands across local reset.
            command(N_CELL-1);
            @(negedge clk);
            local_reset_n = 0;
            read_intent = '0;
            write_intent = '0;
            repeat (2) command(0, N_CELL-1, '0);
            command();
            local_reset_n = 1;
            for (int address = 0; address < N_CELL; address++) command(address);
            repeat (LATENCY+1) command();

            if (!(&sampled_addresses) || !consecutive_alternating || !concurrent_same_bank ||
                !concurrent_other_bank_same_row || !bubble ||
                comparisons != 3*N_CELL + 2*CELL_W + 1)
                $fatal(1, "STORE_COVERAGE addresses=%0d/%0d read_checks=%0d",
                       $countones(sampled_addresses), N_CELL, comparisons);
            $display("MEMORY_TX_STORE_PASS addresses=%0d/%0d read_checks=%0d",
                     $countones(sampled_addresses), N_CELL, comparisons);
            $finish;
        end
    end
endmodule
