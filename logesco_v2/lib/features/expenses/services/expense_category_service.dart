import 'package:get/get.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../../core/config/app_config.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/models/api_response.dart';
import '../models/expense_category.dart';

class ExpenseCategoryService {
  final AuthService _authService;

  ExpenseCategoryService(this._authService);

  /// Récupère toutes les catégories de dépenses
  Future<ApiResponse<List<ExpenseCategory>>> getExpenseCategories() async {
    try {
      final token = await _authService.getToken();
      if (token == null) {
        return ApiResponse.error(message: 'Token d\'authentification manquant');
      }

      final response = await http.get(
        Uri.parse('${AppConfig.currentBaseUrl}/expense-categories'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      );

      if (response.statusCode == 200) {
        final jsonData = json.decode(response.body);
        final categories = (jsonData['data'] as List).map((item) => ExpenseCategory.fromJson(item as Map<String, dynamic>)).toList();
        return ApiResponse.success(categories);
      } else {
        final errorData = json.decode(response.body);
        return ApiResponse.error(
          message: errorData['message'] ?? 'expenses_erreur_lors_recuperation_categories'.tr,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'reports_erreur_connexion'.trParams({'e': '${e}'}));
    }
  }

  /// Crée une nouvelle catégorie de dépense
  Future<ApiResponse<ExpenseCategory>> createExpenseCategory(CreateExpenseCategoryRequest request) async {
    try {
      final token = await _authService.getToken();
      if (token == null) {
        return ApiResponse.error(message: 'Token d\'authentification manquant');
      }

      final response = await http.post(
        Uri.parse('${AppConfig.currentBaseUrl}/expense-categories'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: json.encode(request.toJson()),
      );

      if (response.statusCode == 201) {
        final jsonData = json.decode(response.body);
        final category = ExpenseCategory.fromJson(jsonData['data']);
        return ApiResponse.success(category);
      } else {
        final errorData = json.decode(response.body);
        return ApiResponse.error(
          message: errorData['message'] ?? 'expenses_erreur_lors_creation_categorie'.tr,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'reports_erreur_connexion'.trParams({'e': '${e}'}));
    }
  }

  /// Met à jour une catégorie de dépense
  Future<ApiResponse<ExpenseCategory>> updateExpenseCategory(int id, UpdateExpenseCategoryRequest request) async {
    try {
      final token = await _authService.getToken();
      if (token == null) {
        return ApiResponse.error(message: 'Token d\'authentification manquant');
      }

      final response = await http.put(
        Uri.parse('${AppConfig.currentBaseUrl}/expense-categories/$id'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: json.encode(request.toJson()),
      );

      if (response.statusCode == 200) {
        final jsonData = json.decode(response.body);
        final category = ExpenseCategory.fromJson(jsonData['data']);
        return ApiResponse.success(category);
      } else {
        final errorData = json.decode(response.body);
        return ApiResponse.error(
          message: errorData['message'] ?? 'expenses_erreur_lors_mise_jour_categorie'.tr,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'reports_erreur_connexion'.trParams({'e': '${e}'}));
    }
  }

  /// Fusionne une catégorie dans une autre : ses mouvements passent dans la catégorie cible. Renvoie le nombre de mouvements déplacés.
  Future<ApiResponse<int>> mergeExpenseCategory(int sourceId, int targetId) async {
    try {
      final token = await _authService.getToken();
      if (token == null) {
        return ApiResponse.error(message: 'Token d\'authentification manquant');
      }

      final response = await http.post(
        Uri.parse('${AppConfig.currentBaseUrl}/expense-categories/$sourceId/merge'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: json.encode({'targetId': targetId}),
      );

      final data = json.decode(response.body);
      if (response.statusCode == 200) {
        return ApiResponse.success(((data['data'] ?? {})['deplaces'] as num?)?.toInt() ?? 0);
      }
      return ApiResponse.error(message: data['message'] ?? 'expenses_category_merge_error'.tr);
    } catch (e) {
      return ApiResponse.error(message: 'reports_erreur_connexion'.trParams({'e': '${e}'}));
    }
  }

  /// Supprime une catégorie de dépense
  Future<ApiResponse<void>> deleteExpenseCategory(int id) async {
    try {
      final token = await _authService.getToken();
      if (token == null) {
        return ApiResponse.error(message: 'Token d\'authentification manquant');
      }

      final response = await http.delete(
        Uri.parse('${AppConfig.currentBaseUrl}/expense-categories/$id'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      );

      if (response.statusCode == 200) {
        return ApiResponse.success(null);
      } else {
        final errorData = json.decode(response.body);
        return ApiResponse.error(
          message: errorData['message'] ?? 'expenses_erreur_lors_suppression_categorie'.tr,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'reports_erreur_connexion'.trParams({'e': '${e}'}));
    }
  }
}
