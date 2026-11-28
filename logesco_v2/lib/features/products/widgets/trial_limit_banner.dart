import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../core/routes/app_routes.dart';
import '../../subscription/services/trial_product_limit.dart';
import '../services/api_product_service.dart';

/// Bandeau de la liste des produits pendant la période d'essai : « X / 20 produits » et accès à l'activation d'une
/// licence. Invisible hors essai.
class TrialLimitBanner extends StatefulWidget {
  /// Change quand la liste change (création, suppression) : déclenche un nouveau comptage
  final int refreshKey;

  const TrialLimitBanner({super.key, required this.refreshKey});

  @override
  State<TrialLimitBanner> createState() => _TrialLimitBannerState();
}

class _TrialLimitBannerState extends State<TrialLimitBanner> {
  int? _count;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  @override
  void didUpdateWidget(TrialLimitBanner old) {
    super.didUpdateWidget(old);
    if (old.refreshKey != widget.refreshKey) _charger();
  }

  Future<void> _charger() async {
    if (!TrialProductLimit.actif || !Get.isRegistered<ApiProductService>()) return;
    try {
      final n = await Get.find<ApiProductService>().countActiveProducts();
      if (mounted) setState(() => _count = n);
    } catch (_) {/* le bandeau reste simplement masqué */}
  }

  @override
  Widget build(BuildContext context) {
    final count = _count;
    if (count == null || !TrialProductLimit.actif) return const SizedBox.shrink();

    final atteint = count >= TrialProductLimit.maxProduits;
    final couleur = atteint ? Colors.red : Colors.orange;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Material(
        color: couleur.shade50,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: couleur.shade300)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(atteint ? Icons.lock_outline : Icons.info_outline, color: couleur.shade700, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'trial_limit_banner'.trParams({'count': '$count', 'max': '${TrialProductLimit.maxProduits}'}),
                  style: TextStyle(color: couleur.shade900, fontWeight: FontWeight.w600),
                ),
              ),
              TextButton(
                onPressed: () => Get.toNamed(AppRoutes.subscriptionStatus),
                child: Text('trial_limit_activate'.tr),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
