import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'license_log.dart';

/// Second témoin de la période d'essai, HORS du stockage sécurisé de Windows.
///
/// Pourquoi : la date de début d'essai n'est mémorisée que dans le stockage sécurisé
/// (`%APPDATA%\com.example\logesco_v2\flutter_secure_storage.dat`). Supprimer ce dossier redonnait 7 jours d'essai.
/// Ce témoin est écrit dans un AUTRE dossier (`%LOCALAPPDATA%\LOGESCO\license\essai.dat`) : pour relancer un essai il
/// faut maintenant supprimer les deux emplacements.
///
/// Il sert à deux choses :
///  - savoir qu'un essai a déjà été consommé sur ce poste (sa seule présence suffit) ;
///  - restaurer la date de début d'origine si le stockage sécurisé a été vidé : l'essai CONTINUE là où il en était
///    (ou reste expiré), il ne repart pas à zéro.
///
/// Limite assumée : tout ce qui est stocké sur le poste peut être effacé par son propriétaire. Seul un contrôle côté
/// serveur (empreinte de l'appareil) résiste à un formatage complet.
///
/// Aucune méthode ne lève d'erreur : un dossier inaccessible ne doit jamais bloquer l'application.
class TrialMarker {
  /// Pour les tests : dossier de destination à la place de %LOCALAPPDATA%\LOGESCO\license
  @visibleForTesting
  static String? overrideDirectory;

  File? _fichier() {
    try {
      final base = Platform.environment['LOCALAPPDATA'] ?? Platform.environment['TEMP'] ?? Directory.systemTemp.path;
      final dir = Directory(overrideDirectory ?? '$base${Platform.pathSeparator}LOGESCO${Platform.pathSeparator}license');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return File('${dir.path}${Platform.pathSeparator}essai.dat');
    } catch (_) {
      return null;
    }
  }

  /// Enregistre la date de début d'essai (écriture atomique : fichier temporaire puis renommage)
  Future<bool> save(DateTime debut) async {
    final f = _fichier();
    if (f == null) return false;
    try {
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode({'debut': debut.toIso8601String(), 'ecritLe': DateTime.now().toIso8601String()}), flush: true);
      await tmp.rename(f.path);
      return true;
    } catch (e) {
      LicenseLog.error('essai', "écriture du témoin d'essai impossible", e);
      return false;
    }
  }

  /// Date de début d'essai mémorisée ; null si aucun témoin (ou témoin illisible).
  Future<DateTime?> load() async {
    final f = _fichier();
    if (f == null) return null;
    try {
      if (!f.existsSync()) return null;
      final json = jsonDecode(await f.readAsString());
      final debut = json is Map ? json['debut']?.toString() : null;
      return debut == null ? null : DateTime.tryParse(debut);
    } catch (e) {
      LicenseLog.error('essai', "lecture du témoin d'essai impossible", e);
      return null;
    }
  }

  /// Supprime le témoin (réinitialisation explicite par le support uniquement)
  Future<void> clear() async {
    final f = _fichier();
    if (f == null) return;
    try {
      if (f.existsSync()) await f.delete();
      final tmp = File('${f.path}.tmp');
      if (tmp.existsSync()) await tmp.delete();
    } catch (_) {/* sans importance */}
  }
}
