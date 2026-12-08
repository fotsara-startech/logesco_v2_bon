import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import '../../../core/config/app_config.dart';
import '../../../core/services/auth_service.dart';

/// Une copie de la base de données présente dans le dossier des sauvegardes
class BackupFile {
  final String nom;
  final bool automatique;
  final int taille;
  final DateTime date;

  const BackupFile({required this.nom, required this.automatique, required this.taille, required this.date});

  factory BackupFile.fromJson(Map<String, dynamic> json) => BackupFile(
        nom: (json['nom'] ?? '').toString(),
        automatique: json['type'] == 'auto',
        taille: (json['taille'] as num?)?.toInt() ?? 0,
        date: DateTime.tryParse((json['date'] ?? '').toString())?.toLocal() ?? DateTime.now(),
      );

  /// Taille lisible : « 850 Ko », « 12,4 Mo »
  String get tailleLisible {
    if (taille < 1024) return '$taille o';
    if (taille < 1024 * 1024) return '${(taille / 1024).round()} Ko';
    final mo = taille / (1024 * 1024);
    final texte = mo.toStringAsFixed(mo >= 100 ? 0 : 1);
    return '${(Get.locale?.languageCode ?? 'fr') == 'en' ? texte : texte.replaceFirst('.', ',')} Mo';
  }
}

/// État des sauvegardes (`GET /backups`)
class BackupState {
  /// La base est locale (SQLite) : sinon aucune sauvegarde n'est possible depuis l'application
  final bool disponible;
  final String dossier;
  final BackupFile? derniere;
  final bool sauvegardeDuJour;
  final String? derniereErreur;
  final int conserveesAuto;
  final int conserveesManuelles;
  final List<BackupFile> sauvegardes;

  const BackupState({
    required this.disponible,
    required this.dossier,
    this.derniere,
    required this.sauvegardeDuJour,
    this.derniereErreur,
    required this.conserveesAuto,
    required this.conserveesManuelles,
    required this.sauvegardes,
  });

  factory BackupState.fromJson(Map<String, dynamic> json) {
    final conservation = (json['conservation'] as Map?)?.cast<String, dynamic>() ?? const {};
    return BackupState(
      disponible: json['disponible'] == true,
      dossier: (json['dossier'] ?? '').toString(),
      derniere: json['derniere'] is Map ? BackupFile.fromJson((json['derniere'] as Map).cast<String, dynamic>()) : null,
      sauvegardeDuJour: json['sauvegardeDuJour'] == true,
      derniereErreur: json['derniereErreur']?.toString(),
      conserveesAuto: (conservation['auto'] as num?)?.toInt() ?? 30,
      conserveesManuelles: (conservation['manuelles'] as num?)?.toInt() ?? 30,
      sauvegardes: (json['sauvegardes'] as List<dynamic>? ?? const []).map((e) => BackupFile.fromJson((e as Map).cast<String, dynamic>())).toList(),
    );
  }
}

/// Sauvegardes de la base de données depuis l'application. Les erreurs portent le message du serveur, déjà en clair.
class BackupApiService {
  final String _baseUrl = AppConfig.baseUrl;

  Map<String, String> _headers() {
    final token = Get.find<AuthService>().token;
    return {
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  Future<http.Response> _appeler(Future<http.Response> Function() requete) async {
    try {
      return await requete();
    } on TimeoutException {
      throw Exception('backup_error_timeout'.tr);
    } on SocketException {
      throw Exception('backup_error_unreachable'.tr);
    } on http.ClientException {
      throw Exception('backup_error_unreachable'.tr);
    }
  }

  Map<String, dynamic> _lire(http.Response r, String repli) {
    Map<String, dynamic> corps = const {};
    try {
      final decode = jsonDecode(r.body);
      if (decode is Map) corps = decode.cast<String, dynamic>();
    } catch (_) {/* corps illisible : message de repli */}
    if (r.statusCode >= 200 && r.statusCode < 300 && corps['success'] != false) return corps;
    final erreur = corps['error'];
    final message = erreur is Map ? erreur['message']?.toString() : null;
    throw Exception((message != null && message.isNotEmpty) ? message : repli);
  }

  Future<BackupState> lire() async {
    final r = await _appeler(() => http.get(Uri.parse('$_baseUrl/backups'), headers: _headers()).timeout(const Duration(seconds: 15)));
    return BackupState.fromJson((_lire(r, 'backup_error_read'.tr)['data'] as Map).cast<String, dynamic>());
  }

  /// Sauvegarde manuelle immédiate ; renvoie le nom du fichier créé
  Future<String> sauvegarder() async {
    final r = await _appeler(() => http.post(Uri.parse('$_baseUrl/backups'), headers: _headers()).timeout(const Duration(minutes: 3)));
    final data = (_lire(r, 'backup_error_create'.tr)['data'] as Map).cast<String, dynamic>();
    return ((data['sauvegarde'] as Map?)?['nom'] ?? '').toString();
  }
}
