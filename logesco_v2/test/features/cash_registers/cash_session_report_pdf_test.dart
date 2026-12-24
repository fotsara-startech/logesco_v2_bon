import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:logesco_v2/features/cash_registers/models/cash_denominations.dart';
import 'package:logesco_v2/features/company_settings/models/company_profile.dart';
import 'package:logesco_v2/features/cash_registers/services/cash_session_report_service.dart';

Map<String, dynamic> rapport({bool avecComptage = true, bool ouverte = false}) => {
      'session': {
        'id': 7,
        'caisse': {'id': 1, 'nom': 'Caisse 1'},
        'utilisateur': {'id': 2, 'nomUtilisateur': 'awa'},
        'boutique': {'id': 1, 'nom': 'Principale'},
        'dateOuverture': '2027-03-01T08:00:00.000Z',
        'dateFermeture': ouverte ? null : '2027-03-01T18:00:00.000Z',
        'isActive': ouverte,
        'soldeOuverture': 5000,
        'soldeFermeture': ouverte ? null : 30500,
        'soldeAttendu': 30000,
        'ecart': ouverte ? null : 500,
      },
      'resume': {'nombreVentes': 3, 'ventesAnnulees': 1, 'ventesTotal': 30000, 'ventesAvance': 6000, 'ventesCredit': 3000, 'ventesEspeces': 21000, 'autresEntrees': 3000, 'sortiesCaisse': 500, 'depenses': 2000},
      'ventes': [
        {'numeroVente': 'V1', 'date': '2027-03-01T09:00:00.000Z', 'client': 'Paul Mballa', 'statut': 'terminee', 'total': 20000, 'paye': 20000, 'avanceUtilisee': 0, 'especes': 20000, 'restant': 0},
        {'numeroVente': 'V2', 'date': '2027-03-01T10:00:00.000Z', 'client': 'Éloïse Ngô — client «fidèle»', 'statut': 'terminee', 'total': 6000, 'paye': 6000, 'avanceUtilisee': 6000, 'especes': 0, 'restant': 0},
        {'numeroVente': 'V3', 'date': '2027-03-01T11:00:00.000Z', 'client': '', 'statut': 'annulee', 'total': 999, 'paye': 999, 'avanceUtilisee': 0, 'especes': 999, 'restant': 0},
      ],
      'mouvements': [
        {'type': 'entree', 'montant': 3000, 'description': 'Paiement dette', 'date': '2027-03-01T13:00:00.000Z'}
      ],
      'depenses': [
        {'reference': 'M1', 'categorie': 'Transport', 'description': 'Taxi', 'montant': 2000, 'date': '2027-03-01T15:00:00.000Z'}
      ],
      'comptage': avecComptage
          ? {
              'lignes': [
                {'code': 'B10000', 'type': 'billet', 'valeur': 10000, 'quantite': 3, 'montant': 30000},
                {'code': 'B500', 'type': 'billet', 'valeur': 500, 'quantite': 1, 'montant': 500},
              ],
              'total': 30500,
            }
          : null,
      'coupures': [
        for (final c in kCoupures) {'code': c.code, 'type': c.billet ? 'billet' : 'piece', 'valeur': c.valeur}
      ],
    };

/// Petit PNG valide (1 pixel) pour simuler un logo
final Uint8List _logo = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');

void main() {
  test('l\'en-tête de l\'entreprise est imprimé : nom, slogan, adresse, téléphone, e-mail, NUI/RCCM et boutique', () async {
    final company = CompanyProfile(
      name: 'Ets Mballa',
      address: 'Rue 1.234 Akwa',
      location: 'Douala',
      phone: '699000000',
      email: 'contact@mballa.cm',
      nuiRccm: 'M012345678',
      slogan: 'Le bon prix',
    );
    final octets = await CashSessionReportService.generatePdf(rapport(), company: company, logo: _logo, compress: false);
    final texte = latin1.decode(octets, allowInvalid: true);
    // Le PDF écrit chaque mot séparément : (MBALLA)TJ, (Akwa)TJ…
    for (final mot in ['MBALLA', 'prix', 'Akwa', 'Douala', '699000000', 'contact@mballa.cm', 'M012345678', 'Principale']) {
      expect(texte, contains('($mot)'), reason: 'l\'en-tête doit contenir « $mot »');
    }
    expect(texte, contains('/Subtype/Image'), reason: 'le logo est inséré');
  });

  test('sans profil d\'entreprise (serveur injoignable) : en-tête de repli LOGESCO, sans logo', () async {
    final octets = await CashSessionReportService.generatePdf(rapport(), compress: false);
    final texte = latin1.decode(octets, allowInvalid: true);
    expect(texte, contains('(LOGESCO)'));
    expect(texte, isNot(contains('/Subtype/Image')));
  });

  test('le PDF est généré avec comptage saisi, accents et guillemets typographiques compris', () async {
    final octets = await CashSessionReportService.generatePdf(rapport());
    expect(utf8.decode(octets.sublist(0, 5)), '%PDF-');
    expect(octets.length, greaterThan(2000));
  });

  test('le PDF est généré aussi pour une session ouverte et sans comptage (fiche vierge)', () async {
    final octets = await CashSessionReportService.generatePdf(rapport(avecComptage: false, ouverte: true));
    expect(utf8.decode(octets.sublist(0, 5)), '%PDF-');
  });

  test('beaucoup de ventes : le rapport s\'étend sur plusieurs pages sans erreur', () async {
    final data = rapport();
    data['ventes'] = [
      for (var i = 0; i < 150; i++) {'numeroVente': 'V$i', 'date': '2027-03-01T09:00:00.000Z', 'client': 'Client $i', 'statut': 'terminee', 'total': 1000, 'paye': 1000, 'avanceUtilisee': 0, 'especes': 1000, 'restant': 0}
    ];
    final octets = await CashSessionReportService.generatePdf(data);
    expect(octets.length, greaterThan(5000));
  });

  group('comptage par coupures', () {
    test('le total est la somme valeur × quantité', () {
      expect(totalComptage({'B10000': 3, 'B500': 1, 'P100': 12}), 31700);
      expect(totalComptage({}), 0);
    });

    test('les codes sont uniques, billets avant pièces', () {
      expect(kCoupures.map((c) => c.code).toSet().length, kCoupures.length);
      expect(kCoupures.first.valeur, 10000);
    });
  });
}
