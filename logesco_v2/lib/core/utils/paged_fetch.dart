import 'dart:convert';
import 'package:http/http.dart' as http;

/// Lit TOUTES les pages d'une liste paginée du serveur.
///
/// Les listes du serveur (`/sales`, `/financial-movements`…) ne renvoient que 20 éléments par page tant qu'on ne demande
/// rien d'autre, et au plus 100. Un calcul qui additionne ces listes (chiffre d'affaires, dépenses, bénéfice) doit donc
/// les parcourir jusqu'au bout : lire seulement la première page ne comptait que les 20 dernières opérations.
///
/// [fetchPage] reçoit le numéro de page (à partir de 1) et la taille de page, et fait l'appel HTTP.
/// Lève une exception si une page répond autre chose que 200 (l'appelant décide de l'afficher ou de la masquer).
Future<List<dynamic>> fetchAllPages(
  Future<http.Response> Function(int page, int limit) fetchPage, {
  int limit = 100,
  int maxPages = 500,
}) async {
  final all = <dynamic>[];
  for (var page = 1; page <= maxPages; page++) {
    final response = await fetchPage(page, limit);
    if (response.statusCode != 200) {
      throw Exception('Erreur API (page $page) : ${response.statusCode}');
    }
    final body = json.decode(response.body);
    final items = (body is Map ? body['data'] : null);
    if (items is! List || items.isEmpty) break;
    all.addAll(items);

    final pagination = body['pagination'];
    final hasNext = pagination is Map ? pagination['hasNext'] == true : items.length >= limit;
    if (!hasNext) break;
  }
  return all;
}
