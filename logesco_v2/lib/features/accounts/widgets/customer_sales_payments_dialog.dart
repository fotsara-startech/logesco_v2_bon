import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import '../../../core/config/app_config.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/utils/paged_fetch.dart';

/// Une vente d'un client avec le détail de son règlement
class CustomerSalePayment {
  final int id;
  final String numeroVente;
  final DateTime date;
  final String statut;
  final double montantTotal;
  final double avanceUtilisee;
  final double especes;
  final double montantRestant;
  final List<SalePaymentEntry> paiements;

  const CustomerSalePayment({
    required this.id,
    required this.numeroVente,
    required this.date,
    required this.statut,
    required this.montantTotal,
    required this.avanceUtilisee,
    required this.especes,
    required this.montantRestant,
    required this.paiements,
  });

  bool get annulee => statut == 'annulee';

  factory CustomerSalePayment.fromJson(Map<String, dynamic> j) => CustomerSalePayment(
        id: (j['id'] as num).toInt(),
        numeroVente: (j['numeroVente'] ?? '').toString(),
        date: DateTime.tryParse((j['dateVente'] ?? '').toString())?.toLocal() ?? DateTime.now(),
        statut: (j['statut'] ?? '').toString(),
        montantTotal: (j['montantTotal'] as num?)?.toDouble() ?? 0,
        avanceUtilisee: (j['avanceUtilisee'] as num?)?.toDouble() ?? 0,
        especes: (j['especes'] as num?)?.toDouble() ?? 0,
        montantRestant: (j['montantRestant'] as num?)?.toDouble() ?? 0,
        paiements: (j['paiements'] as List<dynamic>? ?? const []).map((e) => SalePaymentEntry.fromJson((e as Map).cast<String, dynamic>())).toList(),
      );
}

/// Une écriture de paiement rattachée à une vente (avance consommée, espèces, règlement ultérieur…)
class SalePaymentEntry {
  final DateTime date;
  final String type;
  final double montant;

  const SalePaymentEntry({required this.date, required this.type, required this.montant});

  factory SalePaymentEntry.fromJson(Map<String, dynamic> j) => SalePaymentEntry(
        date: DateTime.tryParse((j['date'] ?? '').toString())?.toLocal() ?? DateTime.now(),
        type: (j['type'] ?? '').toString(),
        montant: (j['montant'] as num?)?.toDouble() ?? 0,
      );

  /// Libellé lisible : les types connus sont traduits, les autres sont mis en forme à partir de leur nom technique
  String get libelle {
    const connus = {
      'utilisation_avance': 'accounts_pay_type_advance',
      'reste_ajoute_au_solde': 'accounts_pay_type_added_to_balance',
      'paiement_dette': 'accounts_pay_type_debt_payment',
    };
    final cle = connus[type];
    if (cle != null) return cle.tr;
    if (type == 'paiement' || type.isEmpty) return 'accounts_pay_type_cash'.tr;
    final texte = type.replaceAll('_', ' ');
    return texte[0].toUpperCase() + texte.substring(1);
  }
}

/// Toutes les ventes d'un client avec leur détail de règlement : combien a été payé avec l'avance du client, combien en espèces,
/// combien reste dû, et les paiements rattachés à chaque vente. Lecture seule, depuis le compte client.
class CustomerSalesPaymentsDialog extends StatefulWidget {
  final int clientId;
  final String clientName;

  const CustomerSalesPaymentsDialog({super.key, required this.clientId, required this.clientName});

  @override
  State<CustomerSalesPaymentsDialog> createState() => _CustomerSalesPaymentsDialogState();
}

class _CustomerSalesPaymentsDialogState extends State<CustomerSalesPaymentsDialog> {
  List<CustomerSalePayment> _ventes = [];
  bool _chargement = true;
  String? _erreur;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    try {
      final token = Get.find<AuthService>().token;
      final headers = {'Content-Type': 'application/json', if (token != null) 'Authorization': 'Bearer $token'};
      final lignes = await fetchAllPages((page, limit) => http
          .get(Uri.parse('${AppConfig.baseUrl}/accounts/customers/${widget.clientId}/ventes').replace(queryParameters: {'page': '$page', 'limit': '$limit'}), headers: headers)
          .timeout(const Duration(seconds: 30)));
      final ventes = lignes.map((e) => CustomerSalePayment.fromJson((e as Map).cast<String, dynamic>())).toList();
      if (mounted) setState(() => _ventes = ventes);
    } catch (e) {
      if (mounted) setState(() => _erreur = 'accounts_customer_sales_error'.trParams({'e': e.toString().replaceFirst('Exception: ', '')}));
    } finally {
      if (mounted) setState(() => _chargement = false);
    }
  }

  List<CustomerSalePayment> get _valides => _ventes.where((v) => !v.annulee).toList();
  double _somme(double Function(CustomerSalePayment) f) => _valides.fold(0.0, (s, v) => s + f(v));
  String _fcfa(double v) => '${v.toStringAsFixed(0)} FCFA';
  String _date(DateTime d) => DateFormat('dd/MM/yyyy HH:mm').format(d);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('accounts_customer_sales_title'.trParams({'name': widget.clientName})),
      content: SizedBox(
        width: 640,
        height: 520,
        child: _chargement
            ? const Center(child: CircularProgressIndicator())
            : _erreur != null
                ? Center(child: Text(_erreur!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red)))
                : _ventes.isEmpty
                    ? Center(child: Text('accounts_customer_sales_none'.tr))
                    : Column(children: [
                        _resume(),
                        const SizedBox(height: 10),
                        Expanded(child: ListView(children: _ventes.map(_carte).toList())),
                      ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text('close'.tr))],
    );
  }

  Widget _resume() {
    Widget case_(String titre, double valeur, Color couleur) => Expanded(
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: couleur.withOpacity(0.08), borderRadius: BorderRadius.circular(8), border: Border.all(color: couleur.withOpacity(0.3))),
            child: Column(children: [
              Text(titre, style: TextStyle(fontSize: 11, color: Colors.grey.shade700), textAlign: TextAlign.center),
              const SizedBox(height: 2),
              Text(_fcfa(valeur), style: TextStyle(fontWeight: FontWeight.bold, color: couleur, fontSize: 13)),
            ]),
          ),
        );
    return Row(children: [
      case_('accounts_customer_sales_total'.tr, _somme((v) => v.montantTotal), Colors.blueGrey),
      const SizedBox(width: 6),
      case_('accounts_customer_sales_by_advance'.tr, _somme((v) => v.avanceUtilisee), Colors.teal),
      const SizedBox(width: 6),
      case_('accounts_customer_sales_cash'.tr, _somme((v) => v.especes), Colors.green),
      const SizedBox(width: 6),
      case_('accounts_customer_sales_remaining'.tr, _somme((v) => v.montantRestant), Colors.red),
    ]);
  }

  Widget _ligne(String libelle, double valeur, {Color? couleur, bool gras = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(libelle, style: TextStyle(color: Colors.grey.shade700, fontSize: 13)),
          Text(_fcfa(valeur), style: TextStyle(fontWeight: gras ? FontWeight.bold : FontWeight.w600, color: couleur, fontSize: 13)),
        ]),
      );

  Widget _carte(CustomerSalePayment v) {
    final couleurStatut = v.annulee ? Colors.grey : (v.montantRestant > 0 ? Colors.red : Colors.green);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: v.annulee ? Colors.grey.shade100 : null,
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 12),
        title: Row(children: [
          Expanded(child: Text(v.numeroVente, style: TextStyle(fontWeight: FontWeight.bold, decoration: v.annulee ? TextDecoration.lineThrough : null))),
          Text(_fcfa(v.montantTotal), style: const TextStyle(fontWeight: FontWeight.bold)),
        ]),
        subtitle: Row(children: [
          Text(_date(v.date), style: const TextStyle(fontSize: 12)),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(color: couleurStatut.withOpacity(0.12), borderRadius: BorderRadius.circular(8)),
            child: Text(
              v.annulee ? 'accounts_customer_sales_cancelled'.tr : (v.montantRestant > 0 ? 'accounts_customer_sales_unpaid'.tr : 'accounts_customer_sales_paid'.tr),
              style: TextStyle(fontSize: 11, color: couleurStatut, fontWeight: FontWeight.w600),
            ),
          ),
          if (v.avanceUtilisee > 0 && !v.annulee) ...[
            const SizedBox(width: 6),
            Icon(Icons.savings_outlined, size: 14, color: Colors.teal.shade700),
          ],
        ]),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          _ligne('accounts_customer_sales_by_advance'.tr, v.avanceUtilisee, couleur: Colors.teal.shade700),
          _ligne('accounts_customer_sales_cash'.tr, v.especes, couleur: Colors.green.shade700),
          _ligne('accounts_customer_sales_remaining'.tr, v.montantRestant, couleur: v.montantRestant > 0 ? Colors.red.shade700 : null, gras: v.montantRestant > 0),
          if (v.paiements.isNotEmpty) ...[
            const Divider(height: 16),
            Align(alignment: Alignment.centerLeft, child: Text('accounts_customer_sales_payments'.tr, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
            const SizedBox(height: 4),
            ...v.paiements.map((p) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(children: [
                    Expanded(child: Text('${_date(p.date)} · ${p.libelle}', style: const TextStyle(fontSize: 12))),
                    Text(_fcfa(p.montant), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  ]),
                )),
          ],
        ],
      ),
    );
  }
}
