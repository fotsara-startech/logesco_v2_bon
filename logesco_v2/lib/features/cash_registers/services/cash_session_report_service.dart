import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../../core/config/app_config.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/utils/pdf_save_helper.dart';
import '../../../core/utils/pdf_text.dart';
import '../../../core/utils/snackbar_helper.dart';
import '../../company_settings/models/company_profile.dart';
import '../../company_settings/services/company_settings_service.dart';

/// Rapport imprimable d'une session de caisse : informations, récapitulatif, ventes (avance et espèces séparées), mouvements,
/// dépenses et FICHE DE COMPTAGE D'ARGENT (billets et pièces comptés à la fermeture, ou fiche vierge à remplir à la main si
/// aucun comptage n'a été saisi).
class CashSessionReportService {
  static String _fcfa(num v) => '${v.round()} FCFA';
  static String _date(dynamic iso) {
    final d = DateTime.tryParse((iso ?? '').toString())?.toLocal();
    return d == null ? '' : DateFormat('dd/MM/yyyy HH:mm').format(d);
  }

  /// Rapport de la session, tel que le renvoie le serveur (`GET /cash-sessions/:id/rapport`)
  static Future<Map<String, dynamic>> fetchReport(int sessionId) async {
    final token = Get.find<AuthService>().token;
    final response = await http.get(
      Uri.parse('${AppConfig.currentBaseUrl}/cash-sessions/$sessionId/rapport'),
      headers: {'Content-Type': 'application/json', if (token != null) 'Authorization': 'Bearer $token'},
    ).timeout(const Duration(seconds: 30));
    final corps = json.decode(response.body);
    if (response.statusCode != 200 || corps['success'] != true) {
      final message = corps is Map && corps['error'] is Map ? corps['error']['message']?.toString() : null;
      throw Exception(message ?? 'cash_report_error'.tr);
    }
    return (corps['data'] as Map).cast<String, dynamic>();
  }

  /// Profil de l'entreprise (nom, adresse, téléphone…) pour l'en-tête, comme les autres documents imprimés ; null s'il est indisponible
  static Future<CompanyProfile?> _fetchCompany() async {
    try {
      final auth = Get.isRegistered<AuthService>() ? Get.find<AuthService>() : AuthService();
      final res = await CompanySettingsService(auth).getCompanyProfile();
      return res.isSuccess ? res.data : null;
    } catch (_) {
      return null;
    }
  }

  /// Logo de l'entreprise, lu depuis le serveur ; null s'il n'y en a pas
  static Future<Uint8List?> _fetchLogo(CompanyProfile? profile) async {
    if (profile?.logo == null || profile!.logo!.isEmpty) return null;
    try {
      final fichier = profile.logo!.replaceAll('\\', '/').split('/').last;
      final url = '${AppConfig.currentBaseUrl.replaceAll('/api/v1', '')}/uploads/$fichier';
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      return res.statusCode == 200 ? res.bodyBytes : null;
    } catch (_) {
      return null;
    }
  }

  /// Récupère le rapport, génère le PDF et l'ouvre. Les erreurs sont affichées, jamais levées.
  static Future<void> printSession(int sessionId) async {
    try {
      SnackbarHelper.info('cash_report_preparing'.tr, duration: const Duration(seconds: 2));
      final data = await fetchReport(sessionId);
      final company = await _fetchCompany();
      final logo = await _fetchLogo(company);
      final bytes = await generatePdf(data, company: company, logo: logo);
      await savePdfAndOpen(bytes, 'session_caisse_$sessionId.pdf');
    } catch (e) {
      SnackbarHelper.error(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  static final _bleu = PdfColor.fromHex('#1e40af');
  static final _gris = PdfColor.fromHex('#6b7280');

  /// En-tête de l'entreprise, identique à celui des autres documents (bon de commande, inventaire, rapports) : logo, nom,
  /// slogan, adresse, localisation, téléphone, e-mail, NUI/RCCM à gauche ; titre du document, date d'impression et boutique à droite.
  static pw.Widget _enteteEntreprise(CompanyProfile? c, Uint8List? logo, String titre, String? boutique) {
    pw.Widget texte(String t, {double taille = 9, pw.TextStyle? style}) => pw.Padding(padding: const pw.EdgeInsets.only(top: 2), child: pw.Text(pdfSafeText(t), style: style ?? pw.TextStyle(fontSize: taille)));
    return pw.Column(children: [
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(
          flex: 2,
          child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            if (logo != null)
              pw.Container(width: 52, height: 52, margin: const pw.EdgeInsets.only(right: 10), child: pw.Image(pw.MemoryImage(logo), fit: pw.BoxFit.contain)),
            pw.Expanded(
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text(pdfSafeText((c?.name ?? 'LOGESCO').toUpperCase()), style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: _bleu)),
                if (c?.slogan?.isNotEmpty == true) texte(c!.slogan!, style: pw.TextStyle(fontSize: 9, fontStyle: pw.FontStyle.italic, color: _gris)),
                if (c?.address.isNotEmpty == true) texte(c!.address),
                if (c?.location?.isNotEmpty == true) texte(c!.location!),
                if (c?.phone?.isNotEmpty == true) texte('${'pdf_tel'.tr}: ${c!.phone}'),
                if (c?.email?.isNotEmpty == true) texte('Email: ${c!.email}'),
                if (c?.nuiRccm?.isNotEmpty == true) texte('NUI/RCCM: ${c!.nuiRccm}'),
              ]),
            ),
          ]),
        ),
        pw.Expanded(
          flex: 1,
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            pw.Text(pdfSafeText(titre), style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold, color: _bleu), textAlign: pw.TextAlign.right),
            pw.SizedBox(height: 4),
            pw.Text('${'cash_report_printed_on'.tr} ${DateFormat('dd/MM/yyyy').format(DateTime.now())}', style: pw.TextStyle(fontSize: 9, color: _gris), textAlign: pw.TextAlign.right),
            if (boutique != null && boutique.isNotEmpty) ...[
              pw.SizedBox(height: 4),
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: pw.BoxDecoration(color: PdfColor.fromHex('#eff6ff'), borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)), border: pw.Border.all(color: PdfColor.fromHex('#3b82f6'), width: 0.8)),
                child: pw.Text('${'cash_report_shop'.tr}: ${pdfSafeText(boutique)}', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#3b82f6'))),
              ),
            ],
          ]),
        ),
      ]),
      pw.SizedBox(height: 8),
      pw.Divider(color: _bleu, thickness: 2),
    ]);
  }

  static Future<Uint8List> generatePdf(Map<String, dynamic> brut, {CompanyProfile? company, Uint8List? logo, @visibleForTesting bool compress = true}) async {
    final data = pdfSafeData(brut) as Map<String, dynamic>;
    final session = (data['session'] as Map).cast<String, dynamic>();
    final resume = (data['resume'] as Map).cast<String, dynamic>();
    final ventes = (data['ventes'] as List).cast<Map<String, dynamic>>();
    final mouvements = (data['mouvements'] as List).cast<Map<String, dynamic>>();
    final depenses = (data['depenses'] as List).cast<Map<String, dynamic>>();
    final coupures = (data['coupures'] as List).cast<Map<String, dynamic>>();
    final comptage = data['comptage'] is Map ? (data['comptage'] as Map).cast<String, dynamic>() : null;

    final caisse = (session['caisse'] as Map)['nom'];
    final caissier = (session['utilisateur'] as Map)['nomUtilisateur'];
    final boutique = session['boutique'] is Map ? (session['boutique'] as Map)['nom'] : null;
    final fermee = session['dateFermeture'] != null;

    final pdf = pw.Document(compress: compress);
    final gras = pw.TextStyle(fontWeight: pw.FontWeight.bold);
    final petit = const pw.TextStyle(fontSize: 9);

    pw.Widget titre(String t) => pw.Padding(
          padding: const pw.EdgeInsets.only(top: 14, bottom: 6),
          child: pw.Text(t, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12, color: PdfColors.blueGrey800)),
        );

    pw.Widget ligne(String libelle, String valeur, {bool fort = false}) => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 2),
          child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
            pw.Text(libelle, style: fort ? gras : null),
            pw.Text(valeur, style: fort ? gras : null),
          ]),
        );

    pw.Widget tableau(List<String> entetes, List<List<String>> lignes, {Map<int, pw.Alignment>? alignements}) => pw.TableHelper.fromTextArray(
          headers: entetes,
          data: lignes,
          headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
          cellStyle: petit,
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
          cellAlignments: alignements,
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          border: pw.TableBorder.all(color: PdfColors.grey500, width: 0.5),
        );

    final droite = <int, pw.Alignment>{for (var i = 3; i <= 6; i++) i: pw.Alignment.centerRight};

    // ── Fiche de comptage : quantités saisies à la fermeture, sinon fiche vierge à remplir ─────────────────────────
    final quantites = <String, int>{};
    if (comptage != null) {
      for (final l in (comptage['lignes'] as List).cast<Map<String, dynamic>>()) {
        quantites[l['code'].toString()] = (l['quantite'] as num).toInt();
      }
    }
    final comptageSaisi = comptage != null;
    final totalCompte = comptageSaisi ? (comptage['total'] as num).toInt() : null;

    pw.Widget ficheComptage() {
      List<List<String>> lignesCoupures(bool billet) => [
            for (final c in coupures.where((c) => (c['type'] == 'billet') == billet))
              [
                '${c['valeur']}',
                comptageSaisi ? '${quantites[c['code']] ?? 0}' : '',
                comptageSaisi ? '${(c['valeur'] as num).toInt() * (quantites[c['code']] ?? 0)}' : '',
              ]
          ];
      final entetes = ['cash_report_col_denomination'.tr, 'cash_report_col_quantity'.tr, 'cash_report_col_amount'.tr];
      final align = {0: pw.Alignment.centerLeft, 1: pw.Alignment.center, 2: pw.Alignment.centerRight};
      return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        titre('cash_report_count_title'.tr),
        if (!comptageSaisi) pw.Text('cash_report_count_blank_hint'.tr, style: pw.TextStyle(fontSize: 9, fontStyle: pw.FontStyle.italic, color: PdfColors.grey700)),
        pw.SizedBox(height: 4),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text('cash_count_banknotes'.tr, style: gras),
            pw.SizedBox(height: 3),
            tableau(entetes, lignesCoupures(true), alignements: align),
          ])),
          pw.SizedBox(width: 14),
          pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text('cash_count_coins'.tr, style: gras),
            pw.SizedBox(height: 3),
            tableau(entetes, lignesCoupures(false), alignements: align),
          ])),
        ]),
        pw.SizedBox(height: 8),
        ligne('cash_report_counted_total'.tr, comptageSaisi ? _fcfa(totalCompte!) : '................................ FCFA', fort: true),
        if (session['soldeAttendu'] != null) ligne('cash_report_expected'.tr, _fcfa(session['soldeAttendu'] as num)),
        if (session['ecart'] != null) ligne('cash_report_variance'.tr, '${(session['ecart'] as num) >= 0 ? '+' : ''}${_fcfa(session['ecart'] as num)}', fort: true),
      ]);
    }

    pdf.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      footer: (c) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('${'cash_report_printed_on'.tr} ${_date(DateTime.now().toIso8601String())} - ${c.pageNumber}/${c.pagesCount}', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
      ),
      build: (context) => [
        _enteteEntreprise(company, logo, 'cash_report_title'.trParams({'id': '${session['id']}'}), boutique?.toString()),
        pw.SizedBox(height: 10),
        pw.Container(
          padding: const pw.EdgeInsets.all(8),
          decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey500, width: 0.5)),
          child: pw.Column(children: [
            ligne('cash_report_register'.tr, '$caisse'),
            ligne('cash_report_cashier'.tr, '$caissier'),
            ligne('cash_report_opened'.tr, _date(session['dateOuverture'])),
            ligne('cash_report_closed'.tr, fermee ? _date(session['dateFermeture']) : 'cash_report_still_open'.tr),
          ]),
        ),

        titre('cash_report_summary'.tr),
        ligne('cash_report_opening_balance'.tr, _fcfa(session['soldeOuverture'] as num)),
        ligne('cash_report_cash_sales'.tr, '+ ${_fcfa(resume['ventesEspeces'] as num)}'),
        ligne('cash_report_other_inflows'.tr, '+ ${_fcfa(resume['autresEntrees'] as num)}'),
        ligne('cash_report_cash_outflows'.tr, '- ${_fcfa(resume['sortiesCaisse'] as num)}'),
        ligne('cash_report_expenses'.tr, '- ${_fcfa(resume['depenses'] as num)}'),
        pw.Divider(color: PdfColors.grey500),
        if (session['soldeAttendu'] != null) ligne('cash_report_expected'.tr, _fcfa(session['soldeAttendu'] as num), fort: true),
        if (session['soldeFermeture'] != null) ligne('cash_report_declared'.tr, _fcfa(session['soldeFermeture'] as num), fort: true),
        pw.SizedBox(height: 4),
        pw.Text(
          'cash_report_sales_line'.trParams({
            'count': '${resume['nombreVentes']}',
            'total': _fcfa(resume['ventesTotal'] as num),
            'advance': _fcfa(resume['ventesAvance'] as num),
            'credit': _fcfa(resume['ventesCredit'] as num),
          }),
          style: pw.TextStyle(fontSize: 9, color: PdfColors.grey800),
        ),

        ficheComptage(),

        if (ventes.isNotEmpty) ...[
          titre('cash_report_sales_title'.tr),
          tableau(
            ['cash_report_col_number'.tr, 'cash_report_col_date'.tr, 'cash_report_col_customer'.tr, 'cash_report_col_total'.tr, 'cash_report_col_advance'.tr, 'cash_report_col_cash'.tr, 'cash_report_col_remaining'.tr],
            [
              for (final v in ventes)
                [
                  '${v['numeroVente']}${v['statut'] == 'annulee' ? ' (${'cash_report_cancelled'.tr})' : ''}',
                  _date(v['date']),
                  '${v['client']}',
                  '${(v['total'] as num).round()}',
                  '${(v['avanceUtilisee'] as num).round()}',
                  '${(v['especes'] as num).round()}',
                  '${(v['restant'] as num).round()}',
                ]
            ],
            alignements: droite,
          ),
        ],

        if (mouvements.isNotEmpty) ...[
          titre('cash_report_movements_title'.tr),
          tableau(
            ['cash_report_col_date'.tr, 'cash_report_col_type'.tr, 'cash_report_col_description'.tr, 'cash_report_col_amount'.tr],
            [for (final m in mouvements) [_date(m['date']), '${m['type']}', '${m['description']}', '${(m['montant'] as num).round()}']],
            alignements: {3: pw.Alignment.centerRight},
          ),
        ],

        if (depenses.isNotEmpty) ...[
          titre('cash_report_expenses_title'.tr),
          tableau(
            ['cash_report_col_date'.tr, 'cash_report_col_category'.tr, 'cash_report_col_description'.tr, 'cash_report_col_amount'.tr],
            [for (final d in depenses) [_date(d['date']), '${d['categorie']}', '${d['description']}', '${(d['montant'] as num).round()}']],
            alignements: {3: pw.Alignment.centerRight},
          ),
        ],

        pw.SizedBox(height: 30),
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          for (final libelle in ['cash_report_signature_cashier'.tr, 'cash_report_signature_manager'.tr])
            pw.Container(
              width: 220,
              height: 60,
              padding: const pw.EdgeInsets.all(6),
              decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey500, width: 0.5)),
              child: pw.Text(libelle, style: petit),
            ),
        ]),
      ],
    ));

    return pdf.save();
  }
}
