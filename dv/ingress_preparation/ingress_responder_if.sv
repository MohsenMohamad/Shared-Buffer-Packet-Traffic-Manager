package ingress_responder_pins_pkg;
    import ingress_raw_pkg::*;

    typedef struct packed {
        bit initialized, write_offer;
        reservation_t [PORTS-1:0] reserves;
        return_t [PORTS:0] releases;
    } pool_request_t;

    typedef struct packed {
        pool_t old_pool;
        logic [PORTS-1:0] rank_valid;
        logic [PORTS-1:0][7:0] rank_id;
        bit write_accept;
        int unsigned write_id;
    } pool_response_t;

    typedef struct packed {
        write_t write_cmd;
        append_t link_append;
        bit read_enable, tx_enable, abort_enable;
        int unsigned read_address, tx_address, abort_address;
    } payload_request_t;

    typedef struct packed {
        logic [511:0] read_data;
        lookup_t tx_lookup, abort_lookup;
    } payload_response_t;
endpackage

// Set request first, advance prepare_id, then sample/commit once at clk.
// Resolved passive pins are supplied entirely by the external caller.
interface ingress_responder_if #(type Request = bit, type Response = bit);
    bit clk, rst_n, external_responder;
    int unsigned prepare_id, answered_id;
    Request request;
    Response active_response, external_response, response;

    assign response = external_responder ? external_response : active_response;
endinterface
