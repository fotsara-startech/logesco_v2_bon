import 'package:get/get.dart';

import '../../../core/config/app_config.dart';
import '../../../core/utils/exceptions.dart';
import '../controllers/subscription_controller.dart';

/// Limite de produits pendant la période d'essai.
///
/// Un essai (sans licence) est limité à [maxProduits] produits actifs : la création et l'import au-delà sont refusés
/// tant qu'une vraie licence n'est pas activée. Les produits existants ne sont jamais supprimés ni bloqués (vente,
/// consultation, rapports restent libres) : seul l'AJOUT est limité.
///
/// Appliquée par l'application (le backend ne connaît pas le statut de licence) : elle vaut sur les versions où le
/// contrôle de licence est actif (Windows et mobile), pas sur le web.
class TrialProductLimit {
  /// Nombre maximal de produits actifs pendant l'essai
  static const int maxProduits = 20;

  /// L'essai est en cours (sans licence) ET le contrôle de licence est actif sur cette version de l'application
  static bool get actif {
    try {
      if (!AppConfig.enableLicenseControl) return false;
      if (!Get.isRegistered<SubscriptionController>()) return false;
      return Get.find<SubscriptionController>().isTrialActive;
    } catch (_) {
      return false;
    }
  }

  /// Lève une [ApiException] si ajouter [aAjouter] produits dépasse la limite. Sans effet hors essai.
  ///
  /// [compter] renvoie le nombre actuel de produits actifs. Si le comptage échoue (réseau, serveur), l'ajout n'est pas
  /// bloqué : une panne ne doit pas empêcher un client de travailler.
  static Future<void> verifierAjout(Future<int> Function() compter, {int aAjouter = 1}) async {
    if (!actif) return;

    int actuels;
    try {
      actuels = await compter();
    } catch (_) {
      return;
    }

    if (actuels + aAjouter <= maxProduits) return;

    final restant = (maxProduits - actuels).clamp(0, maxProduits);
    final message = aAjouter > 1
        ? 'trial_limit_import'.trParams({'max': '$maxProduits', 'remaining': '$restant', 'count': '$aAjouter'})
        : 'trial_limit_reached'.trParams({'max': '$maxProduits'});
    throw ApiException(message: message, code: 'TRIAL_PRODUCT_LIMIT', statusCode: 402);
  }
}
