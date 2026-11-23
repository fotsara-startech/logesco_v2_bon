import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../controllers/ledger_controller.dart';

/// Règles d'imputation : numéros de comptes utilisés par les écritures automatiques, remises, mots-clés des dépenses et de la caisse.
/// Les valeurs par défaut sont livrées avec l'application ; ce qui est modifié ici est enregistré comme surcharge.
class LedgerRulesPage extends StatefulWidget {
  const LedgerRulesPage({super.key});

  @override
  State<LedgerRulesPage> createState() => _LedgerRulesPageState();
}

class _LedgerRulesPageState extends State<LedgerRulesPage> {
  final c = Get.find<LedgerController>();

  static const _libellesComptes = {
    'clients': 'compta_rule_customers',
    'avancesClients': 'compta_rule_customer_advances',
    'ventesMarchandises': 'compta_rule_sales',
    'remisesAccordees': 'compta_rule_discounts',
    'tvaFacturee': 'compta_rule_vat_collected',
    'tvaRecuperable': 'compta_rule_vat_deductible',
    'tvaDue': 'compta_rule_vat_due',
    'caisse': 'compta_rule_cash',
    'fournisseurs': 'compta_rule_suppliers',
    'avancesFournisseurs': 'compta_rule_supplier_advances',
    'achatsMarchandises': 'compta_rule_purchases',
    'ecartCaisseNegatif': 'compta_rule_cash_shortage',
    'ecartCaissePositif': 'compta_rule_cash_surplus',
  };

  @override
  void initState() {
    super.initState();
    c.chargerRegles();
  }

  bool get _peutModifier => c.peut('MANAGE');

  Future<void> _modifierCompte(String cle, String actuel) async {
    final t = TextEditingController(text: actuel);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text((_libellesComptes[cle] ?? cle).tr),
        content: TextField(controller: t, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'compta_account_number'.tr)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('cancel'.tr)),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text('save'.tr)),
        ],
      ),
    );
    if (ok == true && t.text.trim() != actuel) await c.enregistrerRegles({'comptes': {cle: t.text.trim()}});
  }

  Future<void> _modifierMotsCles(String section, List<List<String>> actuels) async {
    final lignes = actuels.map((x) => [TextEditingController(text: x[0]), TextEditingController(text: x[1])]).toList();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(section == 'depenses' ? 'compta_rule_expense_keywords'.tr : 'compta_rule_cash_keywords'.tr),
          content: SizedBox(
            width: 460,
            height: 420,
            child: ListView(children: [
              Text('compta_rule_keywords_help'.tr, style: const TextStyle(fontSize: 12, color: Colors.grey)),
              for (var i = 0; i < lignes.length; i++)
                Row(children: [
                  Expanded(flex: 3, child: TextField(controller: lignes[i][0], decoration: InputDecoration(labelText: 'compta_rule_keyword'.tr, isDense: true))),
                  const SizedBox(width: 8),
                  Expanded(flex: 2, child: TextField(controller: lignes[i][1], keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'compta_account'.tr, isDense: true))),
                  IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => setLocal(() => lignes.removeAt(i))),
                ]),
              TextButton.icon(
                icon: const Icon(Icons.add),
                label: Text('compta_add_line'.tr),
                onPressed: () => setLocal(() => lignes.add([TextEditingController(), TextEditingController()])),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('cancel'.tr)),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text('save'.tr)),
          ],
        ),
      ),
    );
    if (ok == true) {
      final liste = [
        for (final l in lignes)
          if (l[0].text.trim().isNotEmpty && l[1].text.trim().isNotEmpty) [l[0].text.trim(), l[1].text.trim()]
      ];
      await c.enregistrerRegles({section == 'depenses' ? 'depenses' : 'caisseManuelle': {'motsCles': liste}});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('compta_rules_title'.tr),
        backgroundColor: Colors.green.shade600,
        foregroundColor: Colors.white,
        actions: [
          if (_peutModifier)
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text('compta_rules_reset'.tr),
                    content: Text('compta_rules_reset_confirm'.tr),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('cancel'.tr)),
                      ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text('confirm'.tr)),
                    ],
                  ),
                );
                if (ok == true) await c.reinitialiserRegles();
              },
              child: Text('compta_rules_reset'.tr),
            ),
        ],
      ),
      body: Obx(() {
        final r = c.regles.value;
        if (r == null) return const Center(child: CircularProgressIndicator());
        final eff = Map<String, dynamic>.from(r['effectives'] as Map);
        final surcharges = Map<String, dynamic>.from(r['surcharges'] as Map);
        final comptes = Map<String, dynamic>.from(eff['comptes'] as Map);
        final modifies = Map<String, dynamic>.from(surcharges['comptes'] as Map? ?? {});
        final depenses = Map<String, dynamic>.from(eff['depenses'] as Map);
        final caisse = Map<String, dynamic>.from(eff['caisseManuelle'] as Map);
        final remises = (eff['ventes'] as Map)['remisesEnRrr'] == true;
        List<List<String>> mots(dynamic l) => [for (final x in (l as List)) [x[0].toString(), x[1].toString()]];
        return ListView(padding: const EdgeInsets.all(12), children: [
          Card(
            color: Colors.orange.shade50,
            child: Padding(padding: const EdgeInsets.all(12), child: Text('compta_rules_warning'.tr, style: const TextStyle(fontSize: 12))),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(4, 12, 4, 4), child: Text('compta_rules_accounts'.tr, style: Theme.of(context).textTheme.titleMedium)),
          for (final e in _libellesComptes.entries)
            ListTile(
              dense: true,
              title: Text(e.value.tr),
              subtitle: modifies.containsKey(e.key) ? Text('compta_rules_modified'.tr, style: const TextStyle(color: Colors.orange, fontSize: 11)) : null,
              trailing: Text('${comptes[e.key]}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              onTap: _peutModifier ? () => _modifierCompte(e.key, '${comptes[e.key]}') : null,
            ),
          SwitchListTile(
            title: Text('compta_rule_discounts_switch'.tr),
            subtitle: Text('compta_rule_discounts_help'.tr, style: const TextStyle(fontSize: 12)),
            value: remises,
            onChanged: _peutModifier ? (v) => c.enregistrerRegles({'ventes': {'remisesEnRrr': v}}) : null,
          ),
          Padding(padding: const EdgeInsets.fromLTRB(4, 12, 4, 4), child: Text('compta_rules_keywords'.tr, style: Theme.of(context).textTheme.titleMedium)),
          ListTile(
            title: Text('compta_rule_expense_keywords'.tr),
            subtitle: Text('${'compta_rule_default_account'.tr} : ${depenses['compteParDefaut']} · ${(depenses['motsCles'] as List).length} ${'compta_rule_keywords_count'.tr}'),
            trailing: const Icon(Icons.edit),
            onTap: _peutModifier ? () => _modifierMotsCles('depenses', mots(depenses['motsCles'])) : null,
          ),
          ListTile(
            title: Text('compta_rule_cash_keywords'.tr),
            subtitle: Text('${'compta_rule_cash_waiting'.tr} : ${caisse['attenteEntree']} / ${caisse['attenteSortie']} · ${(caisse['motsCles'] as List).length} ${'compta_rule_keywords_count'.tr}'),
            trailing: const Icon(Icons.edit),
            onTap: _peutModifier ? () => _modifierMotsCles('caisse', mots(caisse['motsCles'])) : null,
          ),
        ]);
      }),
    );
  }
}
