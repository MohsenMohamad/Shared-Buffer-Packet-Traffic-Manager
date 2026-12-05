class queue_model;
    local publication_t fifo[N_Q][N_DESC];
    local int depth[N_Q];

    function void reset();
        foreach (depth[qid]) depth[qid] = 0;
    endfunction

    function publication_t head(int qid);
        if (depth[qid] == 0) return '0;
        return fifo[qid][0];
    endfunction

    function int size(int qid);
        return depth[qid];
    endfunction

    function void pop(int qid);
        for (int position = 1; position < depth[qid]; position++)
            fifo[qid][position-1] = fifo[qid][position];
        depth[qid]--;
    endfunction

    function void append(publication_t publication);
        int qid = int'(publication.owner.qid);
        fifo[qid][depth[qid]] = publication;
        depth[qid]++;
    endfunction
endclass

// Track ownership independently of queue ordering. No stimulus object, pool
// cursor or DUT free count participates in these expectations.
class caller_model;
    phase_t ownership[N_DESC];
    owner_t owner[N_DESC];
    int credit[N_DESC];
`ifdef QUEUE_PRODUCTION
    int beats_remaining[N_DESC];
`endif
    bit seen[N_DESC];
    epoch_t last_epoch[N_DESC];

    function void reset_live();
        foreach (ownership[id]) begin
            ownership[id] = FREE;
            credit[id] = 0;
        end
    endfunction

    function int allocated();
        int used = 0;
        foreach (credit[id]) used += credit[id];
        return used;
    endfunction

    function bit matches_owner(owner_t observed, phase_t phase);
        int id = int'(observed.desc);
        return ownership[id] == phase && owner[id] === observed;
    endfunction

    function int reuse(int id, epoch_t epoch);
        if (!seen[id]) return 0;
        return last_epoch[id] == epoch ? 1 : 2;
    endfunction

    function void reserve(admission_t grant);
        int id = int'(grant.desc);
        ownership[id] = RECEIVING;
        owner[id] = {grant.frame, grant.qid, grant.desc, grant.metadata.tag_value};
        credit[id] = int'(grant.requested);
    endfunction

    function void publish(publication_t publication);
        int id = int'(publication.owner.desc);
        ownership[id] = QUEUED;
`ifdef QUEUE_PRODUCTION
        beats_remaining[id] = (int'(publication.length) + 7) / 8;
`endif
        seen[id] = 1;
        last_epoch[id] = publication.owner.frame.epoch;
    endfunction

    function void return_credit(int id, bit release_id);
        credit[id]--;
`ifdef QUEUE_PRODUCTION
        beats_remaining[id] = release_id ? 0 : beats_remaining[id] - 8;
`endif
        if (release_id) ownership[id] = FREE;
    endfunction

    function void cleanup(int id);
        credit[id] = 0;
        ownership[id] = FREE;
    endfunction

    function bit drained();
        foreach (ownership[id])
            if (ownership[id] != FREE || credit[id] != 0) return 0;
        return 1;
    endfunction
endclass
