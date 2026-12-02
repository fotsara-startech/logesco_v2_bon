import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../services/decisions_service.dart';
import '../views/decision_center_page.dart';

/// Bannière « Décisions à prendre » : visible seulement s'il existe des cas où l'application ne
/// peut pas trancher seule (stock incohérent, réception peut-être en double...). Invisible sinon.
class DecisionsAlert extends StatefulWidget {
  /// Marges autour de la bannière (selon l'écran qui l'accueille)
  final EdgeInsetsGeometry margin;

  /// Pour les tests : service de remplacement
  final DecisionsService? service;

  const DecisionsAlert({super.key, this.margin = const EdgeInsets.fromLTRB(12, 8, 12, 0), this.service});

  @override
  State<DecisionsAlert> createState() => _DecisionsAlertState();
}

class _DecisionsAlertState extends State<DecisionsAlert> {
  late final DecisionsService _service = widget.service ?? DecisionsService();
  List<DecisionCase> _cases = const [];
  int _conflits = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final data = await _service.fetchAll();
    if (mounted && data != null) {
      setState(() {
        _cases = data.cases;
        _conflits = data.conflits.length;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_cases.isEmpty && _conflits == 0) return const SizedBox.shrink();
    final unites = _cases.fold<double>(0, (s, c) => s + c.unitesVenduesSansSortie);

    return Padding(
      padding: widget.margin,
      child: Material(
        color: Colors.orange.shade50,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.orange.shade300)),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () async {
            await Get.to(() => DecisionCenterPage(service: widget.service));
            _load(); // des cas ont pu être traités
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.rule, color: Colors.orange.shade800),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _conflits == 0 ? 'decisions_to_decide_on_stock'.trParams({'count': '${_cases.length}'}) : 'decisions_decision_s_prendre'.trParams({'length_conflits': '${_cases.length + _conflits}'}),
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                      if (_conflits > 0)
                        Text('decisions_conflit_s_synchronisation_bloquent_envoi_donnees'.trParams({'conflits': '${_conflits}'}), style: TextStyle(fontSize: 12, color: Colors.red.shade800)),
                      if (unites > 0)
                        Text('decisions_unite_s_vendues_n_ont_jamais'.trParams({'unites': '${unites}'}), style: TextStyle(fontSize: 12, color: Colors.red.shade800)),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
