package ingress_policy_pkg;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;

    typedef struct packed {
        bit granted, route_valid, length_valid, permanent;
        int unsigned qid, demand;
        disposition_code_t reason;
    } verdict_t;

    class ingress_policy;
        static function bit fits(policy_t policy, pool_t prefix, int unsigned qid,
                                 int unsigned demand, int unsigned capacity,
                                 int unsigned queue_count);
            longint unsigned protected_free, new_held, old_excess, new_excess;
            longint signed shared_after;
            new_held = longint'(prefix.held[qid]) + longint'(demand);
            if (!policy.dynamic_policy)
                return new_held <= longint'(policy.limit[qid]);

            protected_free = 0;
            for (int q = 0; q < queue_count; q++) begin
                if (prefix.held[q] < policy.minimum[q])
                    protected_free += longint'(policy.minimum[q]) - longint'(prefix.held[q]);
            end
            old_excess = prefix.held[qid] > policy.minimum[qid] ?
                longint'(prefix.held[qid]) - longint'(policy.minimum[qid]) : 0;
            new_excess = new_held > longint'(policy.minimum[qid]) ?
                new_held - longint'(policy.minimum[qid]) : 0;
            if (new_excess == old_excess)
                return 1;
            shared_after = longint'(prefix.unreserved) - longint'(protected_free) -
                           longint'(new_excess - old_excess);
            if (shared_after < 0 || prefix.unreserved > capacity)
                return 0;
            return new_excess <= (longint'(policy.alpha[qid]) * shared_after) / 256;
        endfunction

        static function verdict_t evaluate(ingress_metadata_t header, policy_t policy,
                                           pool_t prefix, int unsigned egress_count,
                                           int unsigned capacity, int unsigned max_length);
            verdict_t outcome;
            pool_t empty;
            outcome = '0;
            outcome.route_valid = int'(header.destination) < egress_count &&
                                  int'(header.traffic_class) < CLASS_COUNT;
            outcome.length_valid = int'(header.length) >= MIN_FRAME_BYTES &&
                                   int'(header.length) <= max_length;
            if (!outcome.route_valid) begin
                outcome.reason = BAD_ROUTE;
                return outcome;
            end
            outcome.qid = int'(header.destination) * CLASS_COUNT + int'(header.traffic_class);
            if (!outcome.length_valid) begin
                outcome.reason = BAD_LENGTH;
                return outcome;
            end
            outcome.demand = (int'(header.length) + 63) / 64;
            empty = '0;
            empty.unreserved = capacity;
            outcome.permanent = !fits(policy, empty, outcome.qid, outcome.demand,
                                      capacity, egress_count * CLASS_COUNT);
            if (outcome.permanent)
                outcome.reason = QUEUE_LIMIT;
            else if (prefix.free_desc == 0)
                outcome.reason = NO_DESCRIPTOR;
            else if (prefix.unreserved < outcome.demand)
                outcome.reason = NO_CELLS;
            else if (!fits(policy, prefix, outcome.qid, outcome.demand, capacity,
                           egress_count * CLASS_COUNT))
                outcome.reason = QUEUE_LIMIT;
            else
                outcome.granted = 1;
            return outcome;
        endfunction

        static function bit well_framed(stream_beat_t beat, int unsigned consumed,
                                        int unsigned length);
            int unsigned remaining;
            logic [7:0] keep;
            if (consumed >= length)
                return 0;
            remaining = length - consumed;
            keep = remaining >= 8 ? 8'hff : 8'((1 << remaining) - 1);
            return beat.keep == keep && beat.last == (remaining <= 8);
        endfunction
    endclass
endpackage
