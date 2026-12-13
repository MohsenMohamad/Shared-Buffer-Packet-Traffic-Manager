"""Generate disposable candidate sources for named RTL detector qualification."""
import re

DETECTORS = {
    'winner': 'MEM-08',
    'cursor-gap': 'CURSOR_AFTER',
    'binding-edge': 'ISSUE_CREDIT',
    'route-early': 'CAPTURE_EDGE',
    'route-late': 'CAPTURE_EDGE',
    'capture-slot': 'CAPTURE_ROUTE',
    'capture-bubble': 'CAPTURE_EDGE',
    'physical-slot': 'PHYSICAL_CAPTURE',
    'issue-full': 'ISSUE_CREDIT',
    'retire-credit': 'ISSUE_CREDIT',
    'final-link': 'TX_LINK',
    'offer-late': 'MEM-09',
    'offer-early': 'MEM-09',
    'stall-valid': 'MEM-09',
    'final-keep': 'KEEP',
    'last-beat': 'LAST',
    'stalled-return': 'RETURN',
    'early-descriptor': 'RETURN',
    'stale-reset': 'RESET_GATE',
    'bank-select': 'STORE_READ_DATA',
}

OWNERSHIP_PLANTS = {
    'ownership-conservation': (
        'tm_tx_slots',
        'assign retire_here = retire && consume[slot];',
        'assign retire_here = retire && consume[slot] && !cell_ref[slot].address[0];',
    ),
    'ownership-order': (
        'tm_tx_reader',
        'assign read_index = active_unread ? active_index : ~active_index;',
        'assign read_index = active_unread && !(next_owner.present && next_owner.qid[0]) ? '
        'active_index : ~active_index;',
    ),
}


def plant(name):
    return '$test$plusargs("TX_PLANT_' + name + '")'


def edits():
    p = plant
    return {
        'tm_read_arbiter': [
            ('assign grant = by_cursor[cursor];',
             f'assign grant = {p("winner")} ? by_cursor[(int\'(cursor)+1)%N_TX] : by_cursor[cursor];'),
            ('for (int lane = 0; lane < N_TX; lane++) begin',
             f'if ({p("cursor-gap")} && grant == \'0) cursor <= \'0;\n'
             '            for (int lane = 0; lane < N_TX; lane++) begin'),
        ],
        'tm_tx_reader': [
            ('(next_owner.present && selected.position < selected_count));',
             f'(next_owner.present && selected.position < selected_count) || '
             f'({p("binding-edge")} && binding.present));'),
            ("selected.position + cell_count_t'(1) < selected_count;",
             f"(selected.position + cell_count_t'(1) < selected_count || {p('final-link')});"),
        ],
        'tm_tx_routes': [
            ('route_t [LATENCY-1:0] route;',
             'route_t [LATENCY:0] route;\n    route_t selected;'),
            ("route <= '0;", f"begin if (!{p('stale-reset')}) route <= '0; end"),
            ('stage < LATENCY;', 'stage <= LATENCY;'),
            ('assign due_enable = rst_n && route[LATENCY-1].valid;\n'
             '    assign due_egress = route[LATENCY-1].egress;\n'
             '    assign due_slot = route[LATENCY-1].slot;',
             'if (LATENCY == 1) begin : g_early_one\n'
             f'        assign selected = {p("route-early")} ? '
             "'{issue_enable, issue_egress, issue_slot} : "
             f'({p("route-late")} ? route[LATENCY] : route[LATENCY-1]);\n'
             '    end else begin : g_early_two\n'
             f'        assign selected = {p("route-early")} ? route[LATENCY-2] : '
             f'({p("route-late")} ? route[LATENCY] : route[LATENCY-1]);\n'
             '    end\n'
             '    assign due_enable = rst_n && (selected.valid || '
             f'({p("capture-bubble")} && issue_enable));\n'
             '    assign due_egress = selected.egress;\n'
             f'    assign due_slot = selected.slot + tm_memory_tx_pkg::data_slot_t\'({p("capture-slot")});'),
        ],
        'tm_tx_slots': [
            ('logic [DATA_SLOTS-1:0] insert, consume;',
             'logic [DATA_SLOTS-1:0] insert, consume;\n'
             '    logic old_credit;\n'
             f'    assign has_credit = old_credit || {p("issue-full")} || '
             f'({p("retire-credit")} && retire && |(insert & consume));'),
            ("has_credit = 1'b0;", "old_credit = 1'b0;"),
            ('has_credit = state[slot] == FREE;',
             'old_credit = state[slot] == FREE;'),
            ("capture && capture_slot == data_slot_t'(slot);",
             f"capture && capture_slot + data_slot_t'({p('physical-slot')}) == data_slot_t'(slot);"),
        ],
        'tm_memory_tx': [
            ('logic enabled;',
             'logic enabled;\n    logic [N_TX-1:0] stalled_finals;'),
            ('assign retiring_address[lane] = head_cell.address;',
             'assign stalled_finals[lane] = beat_eligible && !egress_ready[lane] && '
             "remaining[lane] == beat_count_t'(1);\n"
             '        assign retiring_address[lane] = head_cell.address;'),
            ('.accepted_cell_final(cell_final), .accept,',
             f'.accepted_cell_final(cell_final | ({p("stalled-return")} ? stalled_finals : \'0)), .accept,'),
            ('logic has_credit, beat_eligible;',
             'logic has_credit, beat_eligible, seen_eligible, stalled_offer, internal_eligible;'),
            ('assign beat_eligible = enabled && active_owner[lane].present && head_buffered[lane];',
             'assign internal_eligible = enabled && active_owner[lane].present && head_buffered[lane];\n'
             '        always_ff @(posedge clk or negedge rst_n) begin\n'
             "            if (!rst_n) begin seen_eligible <= 0; stalled_offer <= 0; end\n"
             "            else begin\n"
             "                seen_eligible <= internal_eligible;\n"
             "                stalled_offer <= internal_eligible && !egress_ready[lane];\n"
             "            end\n"
             "        end\n"
             f'        assign beat_eligible = (internal_eligible && (!{p("offer-late")} || seen_eligible) && '
             f'(!{p("stall-valid")} || !stalled_offer)) || '
             f'({p("offer-early")} && enabled && active_owner[lane].present);'),
        ],
        'tm_tx_serializer': [
            ('keep: keep_mask(last, TAIL_W\'(metadata.length)), last: last',
             f'keep: ({p("final-keep")} && last ? \'1 : keep_mask(last, TAIL_W\'(metadata.length))), '
             f'last: (last || ({p("last-beat")} && remaining == beat_count_t\'(2)))'),
        ],
        'tm_tx_returns': [
            ('assign tx_final[lane] = accept[lane].frame_final;',
             f'assign tx_final[lane] = accept[lane].frame_final || ({p("early-descriptor")} && tx_present[lane]);'),
        ],
        'tm_payload_banked': [
            ('read_data <= bank_data[read_bank];',
             f'read_data <= bank_data[read_bank ^ {p("bank-select")}];'),
        ],
    }


def create(root, directory, static_plant=None):
    directory.mkdir()
    if static_plant in OWNERSHIP_PLANTS:
        module, before, after = OWNERSHIP_PLANTS[static_plant]
        path = f'rtl/multi_egress/{module}.sv'
        text = (root / path).read_text()
        if text.count(before) != 1:
            raise ValueError(f'Ownership plant anchor differs in {path}: {before}')
        modified_path = directory / f'{module}.sv'
        modified_path.write_text(text.replace(before, after))
        return {path: modified_path}
    modified = {}
    for module, replacements in edits().items():
        path = f'rtl/multi_egress/{module}.sv'
        text = (root / path).read_text()
        for before, after in replacements:
            if text.count(before) != 1:
                raise ValueError(f'Plant anchor differs from the candidate in {path}: {before}')
            text = text.replace(before, after)
        if static_plant:
            text = re.sub(r'\$test\$plusargs\("TX_PLANT_([^"]+)"\)',
                          lambda match: "1'b1" if match[1] == static_plant else "1'b0", text)
            if module == 'tm_tx_routes' and static_plant != 'stale-reset':
                text = text.replace("begin if (!1'b0) route <= '0; end", "route <= '0;")
        else:
            # Permanent faults use equivalent activation on a legal coordinate
            # or packet attribute. The nearby legal case changes that input.
            lane_due = "(route[LATENCY-1].valid && route[LATENCY-1].egress == '0)"
            gates = {
                'binding-edge': "binding.metadata.tag_value == 16'h5a31",
                'route-early': f"((issue_enable && issue_egress == '0) || {lane_due} || "
                               "(route[0].valid && route[0].egress == '0))",
                'route-late': f"({lane_due} || (route[LATENCY].valid && route[LATENCY].egress == '0))",
                'capture-slot': "selected.egress == '0",
                'capture-bubble': "issue_egress == '0",
                'physical-slot': 'capture_data[0]',
                'final-link': 'selected.address[0]',
                'offer-late': "active_owner[lane].metadata.tag_value == 16'h5a31",
                'offer-early': "active_owner[lane].metadata.tag_value == 16'h5a31",
                'last-beat': "metadata.tag_value == 16'h5a31",
                'final-keep': "metadata.tag_value != 16'ha001",
                'bank-select': 'read_bank',
            }
            for name, gate in gates.items():
                text = text.replace(plant(name), f'({plant(name)} && ({gate}))')
        new_path = directory / f'{module}.sv'
        new_path.write_text(text)
        modified[path] = new_path
    return modified
