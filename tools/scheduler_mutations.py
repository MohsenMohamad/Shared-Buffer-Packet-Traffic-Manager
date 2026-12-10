"""Disposable scheduler substitutions with SV-selected trigger witnesses."""

# Each anchor must occur once in the candidate source. Changed anchors make
# their corresponding detector unevaluated until its recipe is reviewed.
MUTATIONS = {
    'rr-wrap': ('tm_class_select', (
        ('candidate = cursor + class_id_t\'(offset);',
         """candidate = cursor + class_id_t'(offset);
            if (mode == PACKET_RR && cursor == 3 && eligible[0] && eligible[1] && candidate == 0)
                candidate = 1;"""),
    )),
    'resume-quantum': ('tm_drr_state', (
        ('visit_events[cls] && !visit_open[cls]',
         'visit_events[cls] && (!visit_open[cls] || !current_valid || cursor != CLASS)'),
        ("(visit_open[cls] ? credit_t'(0) : credit_t'(quantum[cls]))",
         "((visit_open[cls] && current_valid && cursor == CLASS) ? credit_t'(0) : credit_t'(quantum[cls]))"),
    )),
    'repeated-park': ('tm_drr_state', (
        ('current_valid && !eligible[cursor]', 'visit_open[cursor] && !eligible[cursor]'),
    )),
    'lost-current': ('tm_drr_state', (
        ("retain_examined ? examined : examined + class_id_t'(1), retain_examined",
         "retain_examined ? examined : examined + class_id_t'(1), 1'b0"),
    )),
    'spurious-current': ('tm_drr_state', (
        ("retain_examined ? examined : examined + class_id_t'(1), retain_examined",
         "retain_examined ? examined : examined + class_id_t'(1), dispatch"),
    )),
    'singleton-empty': ('tm_scheduler_core', (
        ("""depth[FIRST + int'(dispatched_class)] == desc_count_t'(1) &&
            !(append_present && append_qid == binding[egress].qid);""",
         "depth[FIRST + int'(dispatched_class)] == desc_count_t'(1);"),
    )),
    'post-refill': ('tm_scheduler_core', (
        ('head_length[cls] <= queue_balance[Q][31:16]',
         """{1'b0, head_length[cls], 16'b0} <=
                 ({1'b0, queue_balance[Q]} + 33'(queue_config[Q].bucket.rate))"""),
        ('head_length[cls] <= port_balance[egress][31:16]',
         """{1'b0, head_length[cls], 16'b0} <=
                 ({1'b0, port_balance[egress]} + 33'(port_config[egress].bucket.rate))"""),
    )),
    'queue-debit': ('tm_scheduler_core', (
        ("binding[egress].present && dispatched_class == class_id_t'(cls)",
         "binding[egress].present && dispatched_class == class_id_t'(cls + 1)"),
    )),
    'port-debit': ('tm_scheduler_core', (
        ('.charge(binding[egress].present), .length(binding[egress].metadata.length)',
         '.charge(binding[egress].present && egress != 0), .length(binding[egress].metadata.length)'),
    )),
    'saturation-carry': ('tm_token_bucket', (
        ('after_refill >= wide_balance_t\'(capacity)',
         'after_refill[31:0] >= capacity'),
    )),
    'post-edge-window': ('tm_frame_slots', (
        ("remaining <= beat_count_t'(tm_multi_fixed::BIND_REMAINING_BEATS)",
         """remaining <= beat_count_t'(tm_multi_fixed::BIND_REMAINING_BEATS) ||
         (take_beat && remaining == beat_count_t'(tm_multi_fixed::BIND_REMAINING_BEATS + 1))"""),
    )),
    'stale-strict': ('tm_scheduler_core', (
        ('logic drr_attempt, drained;', '''logic drr_attempt, drained;
        logic prior_strict;
        logic [N_CLASS-1:0] stale_eligible;
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) prior_strict <= 0;
            else prior_strict <= eligible[port_config[egress].strict_class];
        end
        always_comb begin
            stale_eligible = eligible;
            if (port_config[egress].mode == tm_multi_fixed::STRICT_DRR &&
                !prior_strict && $countones(eligible) > 1)
                stale_eligible[port_config[egress].strict_class] = 0;
        end'''),
        ('.eligible, .fits_deficit, .select_head', '.eligible(stale_eligible), .fits_deficit, .select_head'),
    )),
    'run-cursor': ('tm_scheduler_core', (
        ('.clk, .rst_n, .window(bind_window[egress]), .mode(port_config[egress].mode)',
         '.clk, .rst_n(rst_n && !(running && !run_enable)), .window(bind_window[egress]), .mode(port_config[egress].mode)'),
    )),
    'duplicate-slot': ('tm_frame_slots', (
        ('write: binding.present && destination == INDEX,',
         'write: binding.present && (destination == INDEX || (retire && !next_owner.present)),'),
    )),
    'wrong-slot': ('tm_frame_slots', (
        ('!active_owner.present || retire ? active_index : ~active_index',
         '!active_owner.present ? active_index : ~active_index'),
    )),
}


def create(root, directory, name):
    module, substitutions = MUTATIONS[name]
    relative = f'rtl/multi_egress/{module}.sv'
    source = (root / relative).read_text()
    for anchor, replacement in substitutions:
        if source.count(anchor) != 1:
            raise ValueError(f'{name} does not identify a unique substitution in {relative}')
        source = source.replace(anchor, replacement)
    copy = directory / f'{module}.sv'
    copy.write_text(source)
    return relative, copy
