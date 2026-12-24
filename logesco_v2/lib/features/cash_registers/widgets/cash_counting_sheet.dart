import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import '../models/cash_denominations.dart';

/// Fiche de comptage d'argent : le caissier saisit le nombre de billets et de pièces de chaque valeur, le total se calcule seul.
/// [onChanged] reçoit les quantités non nulles et leur total à chaque modification.
class CashCountingSheet extends StatefulWidget {
  final void Function(Map<String, int> comptage, int total) onChanged;

  const CashCountingSheet({super.key, required this.onChanged});

  @override
  State<CashCountingSheet> createState() => _CashCountingSheetState();
}

class _CashCountingSheetState extends State<CashCountingSheet> {
  final Map<String, TextEditingController> _champs = {for (final c in kCoupures) c.code: TextEditingController()};

  @override
  void dispose() {
    for (final c in _champs.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, int> get _comptage {
    final m = <String, int>{};
    _champs.forEach((code, c) {
      final n = int.tryParse(c.text) ?? 0;
      if (n > 0) m[code] = n;
    });
    return m;
  }

  void _notifier() {
    final m = _comptage;
    widget.onChanged(m, totalComptage(m));
    setState(() {});
  }

  void _effacer() {
    for (final c in _champs.values) {
      c.clear();
    }
    _notifier();
  }

  Widget _ligne(CashDenomination c) {
    final quantite = int.tryParse(_champs[c.code]!.text) ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        SizedBox(width: 92, child: Text('${c.valeur}', style: const TextStyle(fontWeight: FontWeight.w600))),
        const Text('×  '),
        SizedBox(
          width: 80,
          child: TextField(
            controller: _champs[c.code],
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
            textAlign: TextAlign.center,
            decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 8)),
            onChanged: (_) => _notifier(),
          ),
        ),
        const Spacer(),
        Text('${c.valeur * quantite}', style: TextStyle(fontWeight: FontWeight.w600, color: quantite > 0 ? Colors.black87 : Colors.grey)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = totalComptage(_comptage);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.grey.shade50, borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.grey.shade300)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('cash_count_banknotes'.tr, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        ...kCoupures.where((c) => c.billet).map(_ligne),
        const Divider(height: 18),
        Text('cash_count_coins'.tr, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        ...kCoupures.where((c) => !c.billet).map(_ligne),
        const Divider(height: 18),
        Row(children: [
          Text('cash_count_total'.tr, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          const Spacer(),
          Text('$total FCFA', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.orange.shade800)),
        ]),
        Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: total == 0 ? null : _effacer, icon: const Icon(Icons.clear_all, size: 18), label: Text('cash_count_clear'.tr))),
      ]),
    );
  }
}
