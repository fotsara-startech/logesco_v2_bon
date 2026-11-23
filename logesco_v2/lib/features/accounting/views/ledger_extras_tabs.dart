import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import '../controllers/ledger_controller.dart';
import 'ledger_entry_form_page.dart';

String _jour(dynamic iso) {
  final d = DateTime.tryParse((iso ?? '').toString());
  return d == null ? '' : DateFormat('dd/MM/yyyy').format(d.toUtc());
}

// ───────────────────────────── Lettrage ─────────────────────────────

/// Rapprochement des factures et des règlements d'un même client ou fournisseur.
class LedgerLetteringTab extends StatefulWidget {
  const LedgerLetteringTab({super.key});

  @override
  State<LedgerLetteringTab> createState() => _LedgerLetteringTabState();
}

class _LedgerLetteringTabState extends State<LedgerLetteringTab> {
  final c = Get.find<LedgerController>();
  final Set<int> _selection = {};
  final _codeAnnulation = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => c.chargerLignesALettrer());
  }

  @override
  void dispose() {
    _codeAnnulation.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> get _choisies => c.lignesALettrer.where((l) => _selection.contains(l['id'] as int)).toList();
  int get _debit => _choisies.fold<int>(0, (s, l) => s + (l['debit'] as num).toInt());
  int get _credit => _choisies.fold<int>(0, (s, l) => s + (l['credit'] as num).toInt());
  bool get _memeTiers => _choisies.map((l) => '${l['tiersType']}-${l['tiersId']}').toSet().length <= 1;
  bool get _lettrable => _choisies.length >= 2 && _debit == _credit && _debit > 0 && _memeTiers;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final lignes = c.lignesALettrer;
      final parTiers = <String, List<Map<String, dynamic>>>{};
      for (final l in lignes) {
        parTiers.putIfAbsent('${l['nomTiers']}', () => []).add(l);
      }
      return Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: '411', label: Text('compta_lettering_customers'.tr)),
                ButtonSegment(value: '401', label: Text('compta_lettering_suppliers'.tr)),
              ],
              selected: {c.compteLettrage.value},
              onSelectionChanged: (v) {
                c.compteLettrage.value = v.first;
                _selection.clear();
                c.chargerLignesALettrer();
              },
            ),
            const Spacer(),
            if (c.peut('VALIDATE'))
              TextButton.icon(
                icon: const Icon(Icons.undo),
                label: Text('compta_lettering_cancel'.tr),
                onPressed: () => _demanderCode(context),
              ),
          ]),
        ),
        Expanded(
          child: lignes.isEmpty
              ? Center(child: Text('compta_lettering_none'.tr))
              : ListView(padding: const EdgeInsets.only(bottom: 90), children: [
                  for (final e in parTiers.entries) ...[
                    Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text(e.key, style: Theme.of(context).textTheme.titleSmall)),
                    for (final l in e.value)
                      CheckboxListTile(
                        dense: true,
                        value: _selection.contains(l['id'] as int),
                        onChanged: c.peut('VALIDATE')
                            ? (v) => setState(() {
                                  if (v == true) {
                                    _selection.add(l['id'] as int);
                                  } else {
                                    _selection.remove(l['id'] as int);
                                  }
                                })
                            : null,
                        title: Text('${l['libelle']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${_jour(l['date'])} · ${l['numeroPiece'] ?? ''}'),
                        secondary: Text(
                          (l['debit'] as num) > 0 ? '${'compta_debit'.tr} ${formatFcfa(l['debit'] as num)}' : '${'compta_credit'.tr} ${formatFcfa(l['credit'] as num)}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                  ],
                ]),
        ),
        Container(
          color: _lettrable ? Colors.green.shade50 : Colors.grey.shade100,
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Expanded(child: Text('${'compta_debit'.tr} ${formatFcfa(_debit)} · ${'compta_credit'.tr} ${formatFcfa(_credit)} · ${_memeTiers ? '' : 'compta_lettering_mixed'.tr}')),
            if (c.peut('VALIDATE'))
              ElevatedButton.icon(
                icon: const Icon(Icons.link),
                label: Text('compta_lettering_do'.tr),
                onPressed: _lettrable
                    ? () async {
                        final ok = await c.lettrer(_choisies.map((l) => l['id'] as int).toList());
                        if (ok) setState(_selection.clear);
                      }
                    : null,
              ),
          ]),
        ),
      ]);
    });
  }

  void _demanderCode(BuildContext context) {
    _codeAnnulation.clear();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('compta_lettering_cancel'.tr),
        content: TextField(controller: _codeAnnulation, decoration: InputDecoration(labelText: 'compta_lettering_code'.tr, hintText: 'L00001')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('cancel'.tr)),
          ElevatedButton(
            onPressed: () async {
              final ok = await c.annulerLettrage(_codeAnnulation.text.trim());
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
            child: Text('confirm'.tr),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Rapprochement bancaire ─────────────────────────────

/// Pointage des lignes d'un compte de banque ou de mobile money contre le relevé.
class LedgerReconciliationTab extends StatefulWidget {
  const LedgerReconciliationTab({super.key});

  @override
  State<LedgerReconciliationTab> createState() => _LedgerReconciliationTabState();
}

class _LedgerReconciliationTabState extends State<LedgerReconciliationTab> {
  final c = Get.find<LedgerController>();
  String _compte = '521';
  DateTime _date = DateTime.now();
  final _solde = TextEditingController();
  final Set<int> _aPointer = {};
  final Set<int> _aDepointer = {};

  String get _dateApi => DateFormat('yyyy-MM-dd').format(_date);

  Future<void> _charger() async {
    _aPointer.clear();
    _aDepointer.clear();
    await c.chargerRapprochement(_compte, _dateApi, int.tryParse(_solde.text.replaceAll(' ', '')));
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _solde.dispose();
    super.dispose();
  }

  Widget _ligne(Map<String, dynamic> l, Set<int> choix) => CheckboxListTile(
        dense: true,
        value: choix.contains(l['id'] as int),
        onChanged: c.peut('VALIDATE')
            ? (v) => setState(() {
                  if (v == true) {
                    choix.add(l['id'] as int);
                  } else {
                    choix.remove(l['id'] as int);
                  }
                })
            : null,
        title: Text('${l['libelle']}', maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text('${_jour(l['date'])} · ${l['numeroPiece'] ?? ''}${l['pointage'] != null ? ' · ${l['pointage']}' : ''}'),
        secondary: Text(
          (l['debit'] as num) > 0 ? '+${formatFcfa(l['debit'] as num)}' : '-${formatFcfa(l['credit'] as num)}',
          style: TextStyle(fontWeight: FontWeight.bold, color: (l['debit'] as num) > 0 ? Colors.green : Colors.red),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final r = c.rapprochement.value;
    final enAttente = r == null ? <Map<String, dynamic>>[] : List<Map<String, dynamic>>.from((r['enAttente'] as List).map((x) => Map<String, dynamic>.from(x as Map)));
    final pointees = r == null ? <Map<String, dynamic>>[] : List<Map<String, dynamic>>.from((r['pointees'] as List).map((x) => Map<String, dynamic>.from(x as Map)));
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: '521', label: Text('compta_recon_bank'.tr)),
              ButtonSegment(value: '578', label: Text('compta_recon_mobile'.tr)),
            ],
            selected: {_compte},
            onSelectionChanged: (v) => setState(() {
              _compte = v.first;
              c.rapprochement.value = null;
            }),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.calendar_today),
            label: Text(DateFormat('dd/MM/yyyy').format(_date)),
            onPressed: () async {
              final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2000), lastDate: DateTime(2100));
              if (d != null) setState(() => _date = d);
            },
          ),
          SizedBox(
            width: 170,
            child: TextField(
              controller: _solde,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: 'compta_recon_statement_balance'.tr, suffixText: 'FCFA', isDense: true, border: const OutlineInputBorder()),
            ),
          ),
          ElevatedButton.icon(icon: const Icon(Icons.search), label: Text('compta_recon_compute'.tr), onPressed: _charger),
        ]),
      ),
      if (r == null)
        Expanded(child: Center(child: Text('compta_recon_help'.tr, textAlign: TextAlign.center)))
      else ...[
        Container(
          width: double.infinity,
          color: r['rapproche'] == true ? Colors.green.shade50 : Colors.orange.shade50,
          padding: const EdgeInsets.all(12),
          child: Wrap(spacing: 16, runSpacing: 4, children: [
            Text('${'compta_recon_book_balance'.tr} : ${formatFcfa(r['soldeComptable'] as num)}'),
            Text('${'compta_recon_pointed_balance'.tr} : ${formatFcfa(r['soldePointe'] as num)}'),
            if (r['ecart'] != null) Text('${'compta_recon_gap'.tr} : ${formatFcfa(r['ecart'] as num)}', style: const TextStyle(fontWeight: FontWeight.bold)),
            if (r['rapproche'] == true) Text('compta_recon_done'.tr, style: const TextStyle(color: Colors.green, fontWeight: FontWeight.bold)),
          ]),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.only(bottom: 80), children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text('${'compta_recon_pending'.tr} (${enAttente.length})', style: Theme.of(context).textTheme.titleSmall)),
            for (final l in enAttente) _ligne(l, _aPointer),
            Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text('${'compta_recon_matched'.tr} (${pointees.length})', style: Theme.of(context).textTheme.titleSmall)),
            for (final l in pointees) _ligne(l, _aDepointer),
          ]),
        ),
        if (c.peut('VALIDATE'))
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              ElevatedButton.icon(
                icon: const Icon(Icons.check_circle),
                label: Text('compta_recon_match'.tr),
                onPressed: _aPointer.isEmpty ? null : () async {
                  if (await c.pointer(_aPointer.toList(), _dateApi)) await _charger();
                },
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.undo),
                label: Text('compta_recon_unmatch'.tr),
                onPressed: _aDepointer.isEmpty ? null : () async {
                  if (await c.depointer(_aDepointer.toList())) await _charger();
                },
              ),
            ]),
          ),
      ],
    ]);
  }
}
