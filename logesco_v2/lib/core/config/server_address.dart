import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;

/// Saisie, normalisation et test de l'adresse du serveur LOGESCO (versions web, mobile et poste client).
class ServerAddress {
  /// Adresse d'API complète (`https://hote/api/v1`) à partir de ce que l'utilisateur a tapé, ou null si la saisie est inutilisable.
  ///
  /// Accepte : `https://logesco-x.onrender.com`, `logesco-x.onrender.com` (https ajouté), `192.168.1.5:8080` (http ajouté pour une adresse
  /// de réseau local), avec ou sans `/api/v1`, avec ou sans `/` final.
  static String? normalize(String saisie) {
    var texte = saisie.trim();
    if (texte.isEmpty || texte.contains(RegExp(r'\s'))) return null;

    if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(texte)) {
      texte = '${_estReseauLocal(texte) ? 'http' : 'https'}://$texte';
    }

    final uri = Uri.tryParse(texte);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) return null;
    if (uri.hasPort && (uri.port <= 0 || uri.port > 65535)) return null;

    var chemin = uri.path;
    while (chemin.endsWith('/')) {
      chemin = chemin.substring(0, chemin.length - 1);
    }
    if (chemin.endsWith('/api/v1')) {
      chemin = chemin.substring(0, chemin.length - '/api/v1'.length);
    } else if (chemin.endsWith('/api')) {
      chemin = chemin.substring(0, chemin.length - '/api'.length);
    }

    final port = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host}$port$chemin/api/v1';
  }

  /// Adresse sans le suffixe d'API : `https://hote`
  static String origine(String apiUrl) => apiUrl.replaceAll(RegExp(r'/api/v1/?$'), '');

  /// Nom lisible du serveur : `logesco-x.onrender.com` ou `192.168.1.5:8080`
  static String libelle(String apiUrl) {
    final uri = Uri.tryParse(apiUrl);
    if (uri == null || uri.host.isEmpty) return apiUrl;
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }

  /// localhost, adresse IPv4 (réseau local) ou nom en `.local` / `.lan` : pas de certificat HTTPS à attendre
  static bool _estReseauLocal(String saisie) {
    final hote = saisie.split('/').first.split(':').first.toLowerCase();
    return hote == 'localhost' || hote.endsWith('.local') || hote.endsWith('.lan') || RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(hote);
  }

  /// Interroge `/health` du serveur. Ne lève jamais d'erreur : le résultat dit si le serveur répond et pourquoi sinon.
  static Future<ServerTestResult> test(String apiUrl, {http.Client? client, Duration timeout = const Duration(seconds: 30)}) async {
    final c = client ?? http.Client();
    try {
      final reponse = await c.get(Uri.parse('${origine(apiUrl)}/health')).timeout(timeout);
      if (reponse.statusCode != 200) {
        return ServerTestResult(ok: false, erreur: ServerTestError.reponseInattendue, detail: 'HTTP ${reponse.statusCode}');
      }
      Map<String, dynamic>? corps;
      try {
        final decode = json.decode(reponse.body);
        if (decode is Map) corps = decode.cast<String, dynamic>();
      } catch (_) {/* pas du JSON : ce n'est pas un serveur LOGESCO */}
      if (corps == null || corps['status'] == null) {
        return const ServerTestResult(ok: false, erreur: ServerTestError.pasLogesco);
      }
      return ServerTestResult(ok: true, baseDeDonnees: corps['database']?.toString(), environnement: corps['environment']?.toString());
    } on TimeoutException {
      return const ServerTestResult(ok: false, erreur: ServerTestError.delai);
    } on HandshakeException catch (e) {
      return ServerTestResult(ok: false, erreur: ServerTestError.certificat, detail: e.message);
    } on SocketException catch (e) {
      return ServerTestResult(ok: false, erreur: ServerTestError.injoignable, detail: e.message);
    } on http.ClientException catch (e) {
      return ServerTestResult(ok: false, erreur: ServerTestError.injoignable, detail: e.message);
    } catch (e) {
      return ServerTestResult(ok: false, erreur: ServerTestError.injoignable, detail: e.toString());
    } finally {
      if (client == null) c.close();
    }
  }
}

/// Pourquoi un serveur ne répond pas correctement
enum ServerTestError { injoignable, delai, certificat, reponseInattendue, pasLogesco }

/// Résultat du test d'une adresse de serveur
class ServerTestResult {
  final bool ok;
  final ServerTestError? erreur;
  final String? detail;

  /// Type de base du serveur (`postgresql`, `sqlite`) quand il répond
  final String? baseDeDonnees;
  final String? environnement;

  const ServerTestResult({required this.ok, this.erreur, this.detail, this.baseDeDonnees, this.environnement});
}
