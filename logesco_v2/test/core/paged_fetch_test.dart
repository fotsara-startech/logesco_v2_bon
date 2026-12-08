import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:logesco_v2/core/utils/paged_fetch.dart';

/// Faux serveur : [total] éléments, pages de [limit] au plus, avec le bloc `pagination` du vrai serveur
http.Response page(int total, int numero, int limit) {
  final debut = (numero - 1) * limit;
  final fin = (debut + limit) > total ? total : (debut + limit);
  final items = debut >= total ? <int>[] : List<int>.generate(fin - debut, (i) => debut + i + 1);
  final pages = (total / limit).ceil();
  return http.Response(jsonEncode({'success': true, 'data': items, 'pagination': {'page': numero, 'limit': limit, 'total': total, 'totalPages': pages, 'hasNext': numero < pages}}), 200);
}

void main() {
  test('toutes les pages sont lues : 250 éléments en pages de 100', () async {
    final appels = <int>[];
    final r = await fetchAllPages((p, l) async {
      appels.add(p);
      return page(250, p, l);
    });
    expect(r.length, 250);
    expect(appels, [1, 2, 3]);
    expect(r.first, 1);
    expect(r.last, 250);
  });

  test('la taille de page demandée est de 100 (le maximum accepté par le serveur)', () async {
    int? limite;
    await fetchAllPages((p, l) async {
      limite = l;
      return page(5, p, l);
    });
    expect(limite, 100);
  });

  test('une seule page, une liste vide, et un total exactement égal à la page', () async {
    expect((await fetchAllPages((p, l) async => page(7, p, l))).length, 7);
    expect(await fetchAllPages((p, l) async => page(0, p, l)), isEmpty);
    final r = await fetchAllPages((p, l) async => page(100, p, l));
    expect(r.length, 100);
  });

  test('une page en erreur : exception (l\'appelant décide)', () async {
    expect(
      () => fetchAllPages((p, l) async => p == 2 ? http.Response('{}', 500) : page(250, p, l)),
      throwsA(isA<Exception>()),
    );
  });

  test('sans bloc pagination : s\'arrête quand une page est incomplète', () async {
    final r = await fetchAllPages((p, l) async => http.Response(jsonEncode({'data': List<int>.generate(p == 1 ? 100 : 30, (i) => i)}), 200));
    expect(r.length, 130);
  });
}
