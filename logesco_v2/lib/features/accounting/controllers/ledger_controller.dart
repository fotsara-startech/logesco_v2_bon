import 'dart:typed_data';
import 'package:get/get.dart';
import '../../../core/utils/file_download_helper.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/utils/snackbar_helper.dart';
import '../../boutiques/controllers/boutique_controller.dart';
import '../services/ledger_service.dart';

/// Contrôleur de la comptabilité en partie double (écritures, plan comptable, états, exercices).
class LedgerController extends GetxController {
  final LedgerService _service;

  /// Le service est injectable pour les tests ; par défaut il utilise la session de l'utilisateur connecté
  LedgerController({LedgerService? service}) : _service = service ?? LedgerService(Get.find<AuthService>());

  /// Vérification des droits (module « accounting »). Remplaçable dans les tests.
  static bool Function(String privilege) verificateurDroits = (privilege) {
    try {
      return Get.find<PermissionService>().hasPermission('accounting', privilege);
    } catch (_) {
      return false;
    }
  };

  /// Vrai si l'utilisateur possède le privilège comptable demandé (READ, CREATE, VALIDATE, CLOSE, MANAGE)
  bool peut(String privilege) => verificateurDroits(privilege);

  final isLoading = false.obs;
  final parametres = <String, dynamic>{}.obs;
  final comptes = <Map<String, dynamic>>[].obs;
  final journaux = <Map<String, dynamic>>[].obs;
  final exercices = <Map<String, dynamic>>[].obs;
  final ecritures = <Map<String, dynamic>>[].obs;
  final totalEcritures = 0.obs;

  // Filtres
  final filtreJournal = RxnString();
  final filtreStatut = RxnString();
  final parBoutique = false.obs; // false = toutes les boutiques (consolidé)

  // États
  final grandLivre = Rxn<Map<String, dynamic>>();
  final balance = Rxn<Map<String, dynamic>>();

  LedgerService get service => _service;

  bool get ouvertureFaite => parametres['ouvertureValidee'] == true;
  bool get modeExpert => parametres['modeAffichage'] == 'expert';

  int? get _boutiqueId => parBoutique.value ? BoutiqueController.getActiveBoutiqueId() : null;

  @override
  void onInit() {
    super.onInit();
    refreshAll();
  }

  Future<T?> _run<T>(Future<T> Function() action, {String? succes}) async {
    try {
      final r = await action();
      if (succes != null) SnackbarHelper.success(succes);
      return r;
    } on LedgerException catch (e) {
      SnackbarHelper.error(e.message);
    } catch (e) {
      SnackbarHelper.error(e.toString());
    }
    return null;
  }

  Future<void> refreshAll() async {
    isLoading.value = true;
    try {
      parametres.value = await _service.getParametres();
      journaux.value = await _service.journaux();
      exercices.value = await _service.exercices();
      comptes.value = await _service.comptes();
      derniereGeneration.value = await _service.derniereGeneration();
      erreurs.value = await _service.erreurs();
      await loadEcritures();
    } on LedgerException catch (e) {
      SnackbarHelper.error(e.message);
    } catch (e) {
      SnackbarHelper.error(e.toString());
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> loadEcritures() async {
    final r = await _run(() => _service.ecritures(
          journalCode: filtreJournal.value,
          statut: filtreStatut.value,
          boutiqueId: _boutiqueId,
        ));
    if (r == null) return;
    ecritures.value = List<Map<String, dynamic>>.from(r['ecritures'] as List);
    totalEcritures.value = (r['total'] as num).toInt();
  }

  Future<void> loadComptes({String? q}) async {
    final r = await _run(() => _service.comptes(q: q));
    if (r != null) comptes.value = r;
  }

  // ── Écritures ──
  Future<bool> enregistrerEcriture({int? id, required Map<String, dynamic> donnees}) async {
    final r = await _run(
      () => id == null ? _service.creerEcriture(donnees) : _service.modifierEcriture(id, donnees),
      succes: 'compta_msg_ecriture_enregistree'.tr,
    );
    if (r != null) await loadEcritures();
    return r != null;
  }

  Future<bool> valider(int id) async {
    final r = await _run(() => _service.validerEcriture(id), succes: 'compta_msg_ecriture_validee'.tr);
    if (r != null) await loadEcritures();
    return r != null;
  }

  Future<bool> supprimer(int id) async {
    final ok = await _run(() async {
      await _service.supprimerEcriture(id);
      return true;
    }, succes: 'compta_msg_brouillon_supprime'.tr);
    if (ok == true) await loadEcritures();
    return ok == true;
  }

  Future<bool> contrepasser(int id, {String? motif}) async {
    final r = await _run(() => _service.contrepasser(id, motif: motif), succes: 'compta_msg_contrepassee'.tr);
    if (r != null) await loadEcritures();
    return r != null;
  }

  // ── Plan comptable ──
  Future<bool> creerCompte(String numero, String libelle) async {
    final r = await _run(() => _service.creerCompte({'numero': numero, 'libelle': libelle}), succes: 'compta_msg_compte_cree'.tr);
    if (r != null) await loadComptes();
    return r != null;
  }

  // ── États ──
  Future<void> chargerGrandLivre(String compte, {String? dateDebut, String? dateFin}) async {
    grandLivre.value = await _run(() => _service.grandLivre(compte, dateDebut: dateDebut, dateFin: dateFin, boutiqueId: _boutiqueId));
  }

  Future<void> chargerBalance({String? dateDebut, String? dateFin}) async {
    balance.value = await _run(() => _service.balance(dateDebut: dateDebut, dateFin: dateFin, boutiqueId: _boutiqueId));
  }

  // ── Règles d'imputation ──
  final regles = Rxn<Map<String, dynamic>>();

  Future<void> chargerRegles() async => regles.value = await _run<Map<String, dynamic>?>(() => _service.regles());

  Future<bool> enregistrerRegles(Map<String, dynamic> patch) async {
    final r = await _run<Map<String, dynamic>?>(() => _service.modifierRegles(patch), succes: 'compta_msg_rules_saved'.tr);
    if (r != null) regles.value = r;
    return r != null;
  }

  Future<void> reinitialiserRegles() async {
    final r = await _run<Map<String, dynamic>?>(() => _service.reinitialiserRegles(), succes: 'compta_msg_rules_reset'.tr);
    if (r != null) regles.value = r;
  }

  // ── Erreurs de génération (file persistante) ──
  final erreurs = <Map<String, dynamic>>[].obs;

  Future<void> chargerErreurs() async {
    final r = await _run<List<Map<String, dynamic>>>(() => _service.erreurs());
    if (r != null) erreurs.value = r;
  }

  Future<void> ignorerErreur(int id) async {
    await _run<void>(() => _service.ignorerErreur(id));
    await chargerErreurs();
  }

  // ── Lettrage ──
  final lignesALettrer = <Map<String, dynamic>>[].obs;
  final compteLettrage = '411'.obs;

  Future<void> chargerLignesALettrer() async {
    final r = await _run<List<Map<String, dynamic>>>(() => _service.lignesALettrer(compteLettrage.value));
    if (r != null) lignesALettrer.value = r;
  }

  Future<bool> lettrer(List<int> ids) async {
    final r = await _run<Map<String, dynamic>?>(() => _service.lettrer(ids), succes: 'compta_msg_lettering_done'.tr);
    if (r != null) await chargerLignesALettrer();
    return r != null;
  }

  Future<bool> annulerLettrage(String code) async {
    final r = await _run<Map<String, dynamic>?>(() => _service.delettrer(code), succes: 'compta_msg_lettering_cancelled'.tr);
    if (r != null) await chargerLignesALettrer();
    return r != null;
  }

  // ── Rapprochement bancaire ──
  final rapprochement = Rxn<Map<String, dynamic>>();

  Future<void> chargerRapprochement(String compte, String dateReleve, int? soldeReleve) async {
    rapprochement.value = await _run<Map<String, dynamic>?>(() => _service.rapprochement(compte, dateReleve, soldeReleve));
  }

  Future<bool> pointer(List<int> ids, String dateReleve) async {
    final r = await _run<Map<String, dynamic>?>(() => _service.pointer(ids, dateReleve), succes: 'compta_msg_pointed'.tr);
    return r != null;
  }

  Future<bool> depointer(List<int> ids) async {
    final r = await _run<Map<String, dynamic>?>(() => _service.depointer(ids), succes: 'compta_msg_unpointed'.tr);
    return r != null;
  }

  // ── Liquidation de TVA ──
  Future<void> liquiderTva(int annee, int mois) async {
    final r = await _run<Map<String, dynamic>?>(() => _service.liquiderTva(annee, mois));
    if (r == null) return;
    SnackbarHelper.success((r['ecritureCreee'] == true ? 'compta_msg_vat_posted' : 'compta_msg_vat_uptodate').tr);
    await loadEcritures();
  }

  // ── Écritures automatiques et contrôles ──
  final generationEnCours = false.obs;
  final derniereGeneration = Rxn<Map<String, dynamic>>();
  final controles = Rxn<Map<String, dynamic>>();

  Future<void> chargerDerniereGeneration() async {
    derniereGeneration.value = await _run<Map<String, dynamic>?>(() => _service.derniereGeneration());
  }

  Future<void> lancerGeneration() async {
    generationEnCours.value = true;
    final r = await _run(() => _service.generer());
    generationEnCours.value = false;
    if (r == null) return;
    if (r['ignore'] != null) {
      SnackbarHelper.warning(r['ignore'].toString());
      return;
    }
    derniereGeneration.value = r;
    await chargerErreurs();
    final nbErreurs = (r['erreurs'] as List).length;
    SnackbarHelper.success(nbErreurs == 0 ? 'compta_msg_generation_ok'.tr : 'compta_msg_generation_errors'.trParams({'n': '$nbErreurs'}));
    await loadEcritures();
  }

  Future<void> chargerControles() async {
    controles.value = await _run(() => _service.controles());
  }

  // ── Résumé, états et exports ──
  final resume = Rxn<Map<String, dynamic>>();
  final tableauCourant = Rxn<Map<String, dynamic>>();
  final etatEnCours = false.obs;
  final moisResume = DateTime(DateTime.now().year, DateTime.now().month, 1).obs;

  Future<void> chargerResume() async {
    resume.value = await _run<Map<String, dynamic>?>(() => _service.resume(annee: moisResume.value.year, mois: moisResume.value.month, boutiqueId: _boutiqueId));
  }

  void changerMoisResume(int decalage) {
    final m = moisResume.value;
    moisResume.value = DateTime(m.year, m.month + decalage, 1);
    chargerResume();
  }

  Future<void> chargerTableau(String chemin, Map<String, dynamic> query) async {
    etatEnCours.value = true;
    tableauCourant.value = await _run<Map<String, dynamic>?>(() => _service.tableau(chemin, {...query, 'boutiqueId': _boutiqueId}));
    etatEnCours.value = false;
  }

  /// Télécharge un état ; retourne le chemin du fichier enregistré
  Future<String?> exporter(String chemin, Map<String, dynamic> query, String format, String nomFichier) async {
    final octets = await _run<List<int>>(() => _service.telecharger(chemin, {...query, 'boutiqueId': _boutiqueId}, format));
    if (octets == null) return null;
    final ext = format == 'xlsx' ? 'xlsx' : (format == 'pdf' ? 'pdf' : 'csv');
    final mime = format == 'xlsx' ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' : (format == 'pdf' ? 'application/pdf' : 'text/csv');
    return FileDownloadHelper.saveFile(bytes: Uint8List.fromList(octets), fileName: '$nomFichier.$ext', mimeType: mime);
  }

  Future<void> lettrageAuto(String type) async {
    final r = await _run(() => _service.lettrageAutomatique(type));
    if (r != null) SnackbarHelper.success('compta_msg_lettrage_auto'.trParams({'n': '${r['lettrages']}'}));
  }

  // ── Ouverture reprise de la gestion et journal d'audit ──
  Future<Map<String, dynamic>?> propositionsOuverture() => _run<Map<String, dynamic>?>(() => _service.propositionsOuverture());
  Future<Map<String, dynamic>?> chargerAudit({String? action}) => _run<Map<String, dynamic>?>(() => _service.audit(action: action));

  // ── Immobilisations et clôture ──
  final immobilisations = <Map<String, dynamic>>[].obs;

  Future<void> chargerImmobilisations() async {
    final r = await _run(() => _service.immobilisations());
    if (r != null) immobilisations.value = r;
  }

  Future<bool> creerImmobilisation(Map<String, dynamic> donnees) async {
    final r = await _run(() => _service.creerImmobilisation(donnees), succes: 'compta_msg_asset_created'.tr);
    if (r != null) await chargerImmobilisations();
    return r != null;
  }

  Future<Map<String, dynamic>?> planAmortissement(int id) => _run(() => _service.planAmortissement(id));

  Future<Map<String, dynamic>?> ceder(int id, String date, int prix) async {
    final r = await _run(() => _service.ceder(id, date, prix), succes: 'compta_msg_asset_sold'.tr);
    if (r != null) await chargerImmobilisations();
    return r;
  }

  Future<void> calculerDotations(int exerciceId) async {
    final r = await _run(() => _service.dotations(exerciceId));
    if (r != null) SnackbarHelper.success('compta_msg_depreciation_done'.trParams({'n': '${r['ecritures']}'}));
  }

  Future<int?> valeurStock() => _run(() => _service.valeurStock());

  Future<bool> cloturerExercice(int exerciceId, int valeurStock) async {
    final r = await _run(() => _service.cloturer(exerciceId, valeurStock), succes: 'compta_msg_year_closed'.tr);
    if (r != null) {
      final sauvegarde = r['sauvegarde'];
      if (sauvegarde is Map && sauvegarde['fichier'] != null) SnackbarHelper.info('${'compta_msg_backup_done'.tr} : ${sauvegarde['fichier']}', duration: const Duration(seconds: 8));
      await refreshAll();
    }
    return r != null;
  }

  // ── Exercices, paramètres, ouverture ──
  Future<bool> creerExercice(String libelle, String debut, String fin) async {
    final r = await _run(() => _service.creerExercice({'libelle': libelle, 'dateDebut': debut, 'dateFin': fin}), succes: 'compta_msg_exercice_cree'.tr);
    if (r != null) exercices.value = await _service.exercices();
    return r != null;
  }

  Future<void> basculerPeriode(int exerciceId, int mois, bool verrouiller) async {
    final r = await _run(() => _service.changerPeriode(exerciceId, mois, verrouiller ? 'verrouillee' : 'ouverte'));
    if (r != null) exercices.value = await _service.exercices();
  }

  Future<void> changerParametres(Map<String, dynamic> patch) async {
    final r = await _run(() => _service.updateParametres(patch), succes: 'compta_msg_parametres_enregistres'.tr);
    if (r != null) parametres.value = r;
  }

  Future<bool> enregistrerOuverture(Map<String, dynamic> donnees) async {
    final r = await _run(() => _service.enregistrerOuverture(donnees), succes: 'compta_msg_ouverture_enregistree'.tr);
    if (r != null) await refreshAll();
    return r != null;
  }
}
