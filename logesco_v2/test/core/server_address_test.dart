import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logesco_v2/core/config/server_address.dart';

void main() {
  group('normalize', () {
    test('nom de domaine sans protocole : https ajouté, suffixe d\'API ajouté', () {
      expect(ServerAddress.normalize('logesco-x.onrender.com'), 'https://logesco-x.onrender.com/api/v1');
      expect(ServerAddress.normalize('  https://logesco-x.onrender.com  '), 'https://logesco-x.onrender.com/api/v1');
    });

    test('suffixe d\'API et barres finales : jamais en double', () {
      for (final saisie in [
        'https://logesco-x.onrender.com/',
        'https://logesco-x.onrender.com/api',
        'https://logesco-x.onrender.com/api/',
        'https://logesco-x.onrender.com/api/v1',
        'https://logesco-x.onrender.com/api/v1/',
      ]) {
        expect(ServerAddress.normalize(saisie), 'https://logesco-x.onrender.com/api/v1', reason: saisie);
      }
    });

    test('adresse de réseau local : http, port conservé', () {
      expect(ServerAddress.normalize('192.168.1.20:8080'), 'http://192.168.1.20:8080/api/v1');
      expect(ServerAddress.normalize('localhost:8080'), 'http://localhost:8080/api/v1');
      expect(ServerAddress.normalize('serveur.local'), 'http://serveur.local/api/v1');
      expect(ServerAddress.normalize('http://192.168.1.20:8080/api/v1'), 'http://192.168.1.20:8080/api/v1');
    });

    test('protocole explicite respecté, préfixe de chemin d\'un proxy conservé', () {
      expect(ServerAddress.normalize('http://monserveur.cm'), 'http://monserveur.cm/api/v1');
      expect(ServerAddress.normalize('https://exemple.cm/logesco/api/v1'), 'https://exemple.cm/logesco/api/v1');
    });

    test('saisies inutilisables : null', () {
      for (final saisie in ['', '   ', 'ftp://x.cm', 'https://', 'deux mots', 'https://x.cm:99999', 'https://x.cm:0']) {
        expect(ServerAddress.normalize(saisie), isNull, reason: '"$saisie"');
      }
    });
  });

  test('origine et libellé', () {
    expect(ServerAddress.origine('https://logesco-x.onrender.com/api/v1'), 'https://logesco-x.onrender.com');
    expect(ServerAddress.libelle('https://logesco-x.onrender.com/api/v1'), 'logesco-x.onrender.com');
    expect(ServerAddress.libelle('http://192.168.1.20:8080/api/v1'), '192.168.1.20:8080');
  });

  group('test de connexion', () {
    test('serveur LOGESCO : succès avec le type de base', () async {
      Uri? vue;
      final client = MockClient((req) async {
        vue = req.url;
        return http.Response('{"status":"OK","environment":"cloud","database":"postgresql"}', 200);
      });
      final r = await ServerAddress.test('https://x.onrender.com/api/v1', client: client);
      expect(r.ok, isTrue);
      expect(r.baseDeDonnees, 'postgresql');
      expect(vue.toString(), 'https://x.onrender.com/health');
    });

    test('réponse qui n\'est pas LOGESCO : refusée', () async {
      final html = MockClient((_) async => http.Response('<html>Hello</html>', 200));
      expect((await ServerAddress.test('https://x.cm/api/v1', client: html)).erreur, ServerTestError.pasLogesco);
      final autreJson = MockClient((_) async => http.Response('{"hello":1}', 200));
      expect((await ServerAddress.test('https://x.cm/api/v1', client: autreJson)).erreur, ServerTestError.pasLogesco);
    });

    test('statut d\'erreur, réseau coupé, certificat refusé et délai dépassé', () async {
      expect((await ServerAddress.test('https://x.cm/api/v1', client: MockClient((_) async => http.Response('', 503)))).erreur, ServerTestError.reponseInattendue);
      expect((await ServerAddress.test('https://x.cm/api/v1', client: MockClient((_) async => throw const SocketException('hors ligne')))).erreur, ServerTestError.injoignable);
      expect((await ServerAddress.test('https://x.cm/api/v1', client: MockClient((_) async => throw http.ClientException('échec')))).erreur, ServerTestError.injoignable);
      expect((await ServerAddress.test('https://x.cm/api/v1', client: MockClient((_) async => throw const HandshakeException('certificat')))).erreur, ServerTestError.certificat);
      final lent = MockClient((_) => Completer<http.Response>().future);
      expect((await ServerAddress.test('https://x.cm/api/v1', client: lent, timeout: const Duration(milliseconds: 50))).erreur, ServerTestError.delai);
    });
  });
}
