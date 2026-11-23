import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:logesco_v2/features/accounting/controllers/ledger_controller.dart';
import 'package:logesco_v2/features/accounting/services/ledger_service.dart';
import 'package:logesco_v2/features/accounting/views/ledger_entry_form_page.dart';
import 'package:logesco_v2/features/accounting/views/ledger_extras_tabs.dart';
import 'package:logesco_v2/features/accounting/views/ledger_opening_dialog.dart';
import 'package:logesco_v2/features/accounting/views/ledger_page.dart';
import 'package:logesco_v2/features/accounting/views/ledger_rules_page.dart';

/// Faux service comptable : renvoie des données fixes et mémorise ce que l'interface lui envoie.
class FakeLedgerService extends Fake implements LedgerService {
  String mode = 'simple';
  bool ouvertureFaite = true;
  final List<String> appels = [];
  Map<String, dynamic>? ouverturePayload;
  Map<String, dynamic>? reglesPatch;
  List<int>? lettrees;
  List<int>? pointees;

  Map<String, dynamic> get _params => {'modeAffichage': mode, 'regime': 'normal', 'ouvertureValidee': ouvertureFaite};

  @override
  Future<Map<String, dynamic>> getParametres() async => _params;
  @override
  Future<List<Map<String, dynamic>>> journaux() async => [
        {'id': 1, 'code': 'OD', 'libelle': 'Opérations diverses', 'type': 'od'},
        {'id': 2, 'code': 'BQ', 'libelle': 'Banque', 'type': 'banque'},
        {'id': 3, 'code': 'CA', 'libelle': 'Caisse', 'type': 'caisse'},
      ];
  @override
  Future<List<Map<String, dynamic>>> exercices() async => [];
  @override
  Future<List<Map<String, dynamic>>> comptes({String? q}) async => [
        {'numero': '4441', 'libelle': 'État, TVA due', 'systeme': true},
        {'numero': '521', 'libelle': 'Banques', 'systeme': true},
        {'numero': '571', 'libelle': 'Caisse', 'systeme': true},
      ];
  @override
  Future<Map<String, dynamic>?> derniereGeneration() async => null;
  @override
  Future<List<Map<String, dynamic>>> erreurs() async => [
        {'id': 7, 'sourceType': 'vente', 'sourceId': 12, 'message': 'Aucun exercice ne couvre cette date', 'occurrences': 3},
      ];
  @override
  Future<Map<String, dynamic>> ecritures({String? journalCode, String? statut, int? boutiqueId, int page = 1}) async => {'ecritures': [], 'total': 0};
  @override
  Future<Map<String, dynamic>> resume({int? annee, int? mois, int? boutiqueId}) async => {
        'resultat': 125000, 'chiffreAffaires': 400000, 'charges': 275000, 'tresorerie': 90000, 'creancesClients': 30000,
        'dettesFournisseurs': 20000, 'stock': 60000, 'tvaAPayer': 11550, 'creditTva': 0, 'topCharges': [],
      };
  @override
  Future<Map<String, dynamic>> tableau(String chemin, Map<String, dynamic> query) async => {
        'titre': 'Compte de résultat', 'sousTitre': 'Exercice test',
        'colonnes': [{'cle': 'libelle', 'libelle': 'Rubrique'}, {'cle': 'montant', 'libelle': 'Montant', 'type': 'montant'}],
        'lignes': [{'libelle': 'RÉSULTAT NET', 'montant': 125000, 'gras': true}],
      };
  @override
  Future<Map<String, dynamic>> propositionsOuverture() async => {
        'caisse': 250000, 'stock': 100000,
        'clients': [{'clientId': 1, 'nom': 'Atangana', 'montant': 40000}, {'clientId': 2, 'nom': 'Biyiha', 'montant': -15000}],
        'fournisseurs': [{'fournisseurId': 1, 'nom': 'Grossiste', 'montant': 70000}],
      };
  @override
  Future<Map<String, dynamic>> enregistrerOuverture(Map<String, dynamic> p) async {
    ouverturePayload = p;
    return {};
  }

  @override
  Future<List<Map<String, dynamic>>> lignesALettrer(String compte) async => [
        {'id': 11, 'tiersType': 'client', 'tiersId': 1, 'nomTiers': 'Atangana', 'date': '2027-02-01T00:00:00.000Z', 'numeroPiece': 'VT-1', 'libelle': 'Facture', 'debit': 5000, 'credit': 0},
        {'id': 12, 'tiersType': 'client', 'tiersId': 1, 'nomTiers': 'Atangana', 'date': '2027-02-10T00:00:00.000Z', 'numeroPiece': 'CA-1', 'libelle': 'Règlement', 'debit': 0, 'credit': 5000},
        {'id': 13, 'tiersType': 'client', 'tiersId': 2, 'nomTiers': 'Biyiha', 'date': '2027-02-11T00:00:00.000Z', 'numeroPiece': 'VT-2', 'libelle': 'Autre facture', 'debit': 800, 'credit': 0},
      ];
  @override
  Future<Map<String, dynamic>> lettrer(List<int> ligneIds) async {
    lettrees = ligneIds;
    return {'code': 'L00001', 'lignes': ligneIds.length, 'montant': 5000};
  }

  @override
  Future<Map<String, dynamic>> rapprochement(String compte, String dateReleve, int? soldeReleve) async => {
        'soldeComptable': -100000, 'soldePointe': 0, 'soldeReleve': soldeReleve, 'ecart': soldeReleve, 'rapproche': false,
        'enAttente': [
          {'id': 21, 'date': '2027-03-01T00:00:00.000Z', 'numeroPiece': 'AN-1', 'libelle': 'Solde de départ', 'debit': 500000, 'credit': 0, 'pointage': null},
          {'id': 22, 'date': '2027-04-15T00:00:00.000Z', 'numeroPiece': 'OD-1', 'libelle': 'Achat ordinateur', 'debit': 0, 'credit': 600000, 'pointage': null},
        ],
        'pointees': [],
      };
  @override
  Future<Map<String, dynamic>> pointer(List<int> ligneIds, String dateReleve) async {
    pointees = ligneIds;
    return {'code': 'RB20271231', 'lignes': ligneIds.length};
  }

  @override
  Future<Map<String, dynamic>> regles() async => {
        'defauts': {},
        'surcharges': {'comptes': {'caisse': '5711'}},
        'effectives': {
          'comptes': {'clients': '411', 'avancesClients': '4191', 'ventesMarchandises': '701', 'remisesAccordees': '709', 'tvaFacturee': '4431', 'tvaRecuperable': '4452', 'tvaDue': '4441', 'caisse': '5711', 'fournisseurs': '401', 'avancesFournisseurs': '4091', 'achatsMarchandises': '601', 'ecartCaisseNegatif': '658', 'ecartCaissePositif': '758'},
          'ventes': {'remisesEnRrr': true},
          'depenses': {'compteParDefaut': '658', 'motsCles': [['loyer', '622']]},
          'caisseManuelle': {'attenteEntree': '4712', 'attenteSortie': '4711', 'motsCles': [['apport', '462']]},
        },
      };
  @override
  Future<Map<String, dynamic>> modifierRegles(Map<String, dynamic> patch) async {
    reglesPatch = patch;
    return regles();
  }
}

Future<(LedgerController, FakeLedgerService)> _monter(WidgetTester tester, Widget page, {String mode = 'simple', bool ouverture = true}) async {
  tester.view.physicalSize = const Size(1300, 1800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final service = FakeLedgerService()
    ..mode = mode
    ..ouvertureFaite = ouverture;
  final controller = Get.put(LedgerController(service: service));
  await tester.pumpWidget(GetMaterialApp(home: page));
  await tester.pumpAndSettle();
  return (controller, service);
}

/// Ouvre un onglet de la barre défilante (le fait défiler jusqu'à lui s'il est hors écran)
Future<void> _ouvrirOnglet(WidgetTester tester, String cle) async {
  final onglet = find.text(cle);
  expect(onglet, findsOneWidget, reason: 'onglet $cle');
  await tester.ensureVisible(onglet);
  await tester.pumpAndSettle();
  await tester.tap(onglet);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    Get.testMode = true;
    LedgerController.verificateurDroits = (_) => true;
  });
  tearDown(Get.reset);

  group('Page de comptabilité', () {
    testWidgets('mode simple : résumé, états et paramètres seulement', (tester) async {
      await _monter(tester, const LedgerPage());
      expect(find.text('compta_tab_summary'), findsOneWidget);
      expect(find.text('compta_tab_states'), findsOneWidget);
      expect(find.text('compta_tab_settings'), findsOneWidget);
      expect(find.text('compta_tab_entries'), findsNothing);
      expect(find.text('compta_tab_lettering'), findsNothing);
      expect(find.text('compta_tab_reconciliation'), findsNothing);
    });

    testWidgets('mode expert : tous les onglets comptables', (tester) async {
      await _monter(tester, const LedgerPage(), mode: 'expert');
      for (final cle in ['compta_tab_summary', 'compta_tab_states', 'compta_tab_entries', 'compta_tab_chart', 'compta_tab_ledger', 'compta_tab_balance', 'compta_tab_assets', 'compta_tab_lettering', 'compta_tab_reconciliation', 'compta_tab_fiscal_years']) {
        expect(find.text(cle), findsOneWidget, reason: cle);
      }
    });

    testWidgets('le résumé affiche le résultat du mois en FCFA', (tester) async {
      await _monter(tester, const LedgerPage());
      expect(find.textContaining('125 000'), findsWidgets);
      expect(find.text('compta_summary_vat'), findsOneWidget);
    });

    testWidgets('l\'ouverture manquante est signalée', (tester) async {
      await _monter(tester, const LedgerPage(), ouverture: false);
      expect(find.text('compta_opening_needed'), findsOneWidget);
      expect(find.text('compta_opening_start'), findsWidgets);
    });

    testWidgets('l\'état choisi s\'affiche en tableau', (tester) async {
      await _monter(tester, const LedgerPage());
      await _ouvrirOnglet(tester, 'compta_tab_states');
      expect(find.text('RÉSULTAT NET'), findsOneWidget);
      expect(find.text('125 000'), findsOneWidget);
      expect(find.text('PDF'), findsOneWidget);
      expect(find.text('compta_export_accountant'), findsOneWidget);
    });
  });

  group('Droits', () {
    testWidgets('lecture seule : aucun bouton de saisie ni de validation', (tester) async {
      LedgerController.verificateurDroits = (p) => p == 'READ';
      await _monter(tester, const LedgerPage(), mode: 'expert');
      await _ouvrirOnglet(tester, 'compta_tab_entries');
      expect(find.text('compta_new_entry'), findsNothing);
      await _ouvrirOnglet(tester, 'compta_tab_fiscal_years');
      expect(find.text('compta_new_fiscal_year'), findsNothing);
      expect(find.text('compta_auto_run'), findsNothing);
      expect(find.text('compta_audit_title'), findsNothing);
    });

    testWidgets('avec les droits : les boutons sont là', (tester) async {
      await _monter(tester, const LedgerPage(), mode: 'expert');
      await _ouvrirOnglet(tester, 'compta_tab_entries');
      expect(find.text('compta_new_entry'), findsOneWidget);
      await _ouvrirOnglet(tester, 'compta_tab_fiscal_years');
      expect(find.text('compta_auto_run'), findsOneWidget);
    });

    testWidgets('les erreurs de génération persistantes sont listées avec leur compteur', (tester) async {
      await _monter(tester, const LedgerPage(), mode: 'expert');
      await _ouvrirOnglet(tester, 'compta_tab_fiscal_years');
      expect(find.textContaining('vente #12'), findsOneWidget);
      expect(find.textContaining('×3'), findsOneWidget);
      expect(find.text('compta_error_ignore'), findsOneWidget);
    });
  });

  group('Saisie d\'écriture', () {
    testWidgets('un modèle préremplit les comptes ; l\'équilibre active l\'enregistrement', (tester) async {
      final (c, _) = await _monter(tester, const LedgerEntryFormPage());
      expect(find.text('compta_unbalanced'), findsNothing);
      await tester.tap(find.byWidgetPredicate((w) => w is DropdownButtonFormField).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('compta_tpl_vat_payment').last);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, '4441 - État, TVA due'), findsOneWidget);
      expect(find.widgetWithText(TextField, '521 - Banques'), findsOneWidget);

      final montants = find.byWidgetPredicate((w) => w is TextField && w.keyboardType == TextInputType.number);
      await tester.enterText(montants.at(0), '11550');
      await tester.pump();
      expect(find.textContaining('compta_unbalanced'), findsOneWidget);
      await tester.enterText(montants.at(3), '11550');
      await tester.pump();
      expect(find.text('compta_balanced'), findsOneWidget);
      expect(c.comptes.length, 3);
    });
  });

  group('Ouverture', () {
    testWidgets('reprise de la gestion : tiers par tiers, sans ligne globale en double', (tester) async {
      final (_, service) = await _monter(tester, Scaffold(body: Builder(builder: (ctx) => ElevatedButton(onPressed: () => showDialog(context: ctx, builder: (_) => const LedgerOpeningDialog()), child: const Text('ouvrir')))));
      await tester.tap(find.text('ouvrir'));
      await tester.pumpAndSettle();
      expect(find.text('compta_opening_import'), findsOneWidget);
      await tester.tap(find.text('compta_opening_import'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2 compta_opening_customers'), findsOneWidget);
      expect(find.textContaining('1 compta_opening_suppliers'), findsOneWidget);
      // les lignes globales « créances clients » et « dettes fournisseurs » disparaissent au profit du détail
      expect(find.textContaining('compta_open_receivables'), findsNothing);
      expect(find.textContaining('compta_open_payables'), findsNothing);
      // actif 250 000 + 100 000 + 40 000 = 390 000 ; passif 15 000 + 70 000 = 85 000 : écart de 305 000
      expect(find.textContaining('305 000'), findsOneWidget);

      await tester.tap(find.text('compta_opening_confirm'));
      await tester.pumpAndSettle();
      final p = service.ouverturePayload!;
      expect((p['clients'] as List).length, 2);
      expect((p['fournisseurs'] as List).single['montant'], 70000);
      final comptes = (p['soldes'] as List).map((s) => s['compteNumero']).toList();
      expect(comptes, containsAll(['571', '31']));
      expect(comptes, isNot(contains('411')));
      expect(comptes, isNot(contains('401')));
    });
  });

  group('Lettrage', () {
    testWidgets('on ne peut lettrer que des lignes qui s\'équilibrent', (tester) async {
      final (_, service) = await _monter(tester, const Scaffold(body: LedgerLetteringTab()));
      final bouton = find.widgetWithText(ElevatedButton, 'compta_lettering_do');
      expect(tester.widget<ElevatedButton>(bouton).onPressed, isNull);
      await tester.tap(find.text('Facture'));
      await tester.pump();
      expect(tester.widget<ElevatedButton>(bouton).onPressed, isNull, reason: 'débit seul : déséquilibré');
      await tester.tap(find.text('Règlement'));
      await tester.pump();
      expect(tester.widget<ElevatedButton>(bouton).onPressed, isNotNull);
      await tester.tap(bouton);
      await tester.pumpAndSettle();
      expect(service.lettrees, [11, 12]);
    });

    testWidgets('deux tiers différents ne se lettrent pas ensemble', (tester) async {
      await _monter(tester, const Scaffold(body: LedgerLetteringTab()));
      final bouton = find.widgetWithText(ElevatedButton, 'compta_lettering_do');
      await tester.tap(find.text('Facture'));
      await tester.tap(find.text('Autre facture'));
      await tester.pump();
      expect(tester.widget<ElevatedButton>(bouton).onPressed, isNull);
    });
  });

  group('Rapprochement bancaire', () {
    testWidgets('affichage des soldes et pointage des lignes cochées', (tester) async {
      final (_, service) = await _monter(tester, const Scaffold(body: LedgerReconciliationTab()));
      await tester.enterText(find.byType(TextField).first, '500000');
      await tester.tap(find.text('compta_recon_compute'));
      await tester.pumpAndSettle();
      expect(find.textContaining('-100 000'), findsOneWidget);
      expect(find.textContaining('compta_recon_book_balance'), findsOneWidget);
      expect(find.text('Solde de départ'), findsOneWidget);
      await tester.tap(find.text('Solde de départ'));
      await tester.pump();
      await tester.tap(find.text('compta_recon_match'));
      await tester.pumpAndSettle();
      expect(service.pointees, [21]);
    });
  });

  group('Règles d\'imputation', () {
    testWidgets('liste des comptes, marque les règles modifiées et envoie la modification', (tester) async {
      final (_, service) = await _monter(tester, const LedgerRulesPage());
      expect(find.text('compta_rule_cash'), findsOneWidget);
      expect(find.text('5711'), findsOneWidget);
      expect(find.text('compta_rules_modified'), findsOneWidget);
      await tester.tap(find.text('compta_rule_cash'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '571');
      await tester.tap(find.text('save'));
      await tester.pumpAndSettle();
      expect(service.reglesPatch, {'comptes': {'caisse': '571'}});
    });

    testWidgets('lecture seule : aucune règle n\'est modifiable', (tester) async {
      LedgerController.verificateurDroits = (p) => p == 'READ';
      final (_, service) = await _monter(tester, const LedgerRulesPage());
      await tester.tap(find.text('compta_rule_cash'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(service.reglesPatch, isNull);
    });
  });
}
