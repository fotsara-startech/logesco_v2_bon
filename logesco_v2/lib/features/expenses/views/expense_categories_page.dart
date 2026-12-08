import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../controllers/expense_category_controller.dart';
import '../models/expense_category.dart';
import 'create_expense_category_page.dart';
import '../../../shared/widgets/empty_states.dart';

class ExpenseCategoriesPage extends StatelessWidget {
  const ExpenseCategoriesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = Get.put(ExpenseCategoryController());

    return Scaffold(
      appBar: AppBar(
        title: Text('expenses_categories_title'.tr),
        elevation: 0,
        actions: [
          IconButton(
            onPressed: controller.loadCategories,
            icon: const Icon(Icons.refresh),
            tooltip: 'refresh'.tr,
          ),
        ],
      ),
      body: Column(
        children: [
          // Barre de recherche
          Padding(
            padding: const EdgeInsets.all(16),
            child: Obx(() => TextField(
                  onChanged: controller.searchCategories,
                  decoration: InputDecoration(
                    hintText: 'search'.tr,
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: controller.searchQuery.value.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: controller.clearSearch,
                          )
                        : null,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    filled: true,
                    fillColor: Colors.grey.shade50,
                  ),
                )),
          ),
          // Liste des catégories
          Expanded(
            child: Obx(() {
              if (controller.isLoading.value) {
                return const Center(
                  child: CircularProgressIndicator(),
                );
              }

              if (controller.categories.isEmpty) {
                return EmptyState(
                  icon: Icons.category_outlined,
                  title: 'expenses_categories_empty'.tr,
                  subtitle: 'expenses_categories_empty_subtitle'.tr,
                  actionText: 'expenses_category_create'.tr,
                  onAction: () => Get.to(() => const CreateExpenseCategoryPage()),
                );
              }

              if (controller.filteredCategories.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.search_off,
                        size: 64,
                        color: Colors.grey.shade400,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'no_results'.tr,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.grey.shade600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'try_different_search'.tr,
                        style: TextStyle(
                          color: Colors.grey.shade500,
                        ),
                      ),
                    ],
                  ),
                );
              }

              return RefreshIndicator(
                onRefresh: controller.loadCategories,
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: controller.filteredCategories.length,
                  itemBuilder: (context, index) {
                    final category = controller.filteredCategories[index];
                    return _buildCategoryCard(category, controller);
                  },
                ),
              );
            }),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Get.to(() => const CreateExpenseCategoryPage()),
        icon: const Icon(Icons.add),
        label: Text('expenses_category_new'.tr),
      ),
    );
  }

  Widget _buildCategoryCard(ExpenseCategory category, ExpenseCategoryController controller) {
    Color categoryColor = Colors.blue;
    try {
      categoryColor = Color(int.parse(category.color.replaceFirst('#', '0xFF')));
    } catch (e) {
      categoryColor = Colors.blue;
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: categoryColor.withOpacity(0.1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: categoryColor.withOpacity(0.3)),
          ),
          child: Icon(
            Icons.category,
            color: categoryColor,
            size: 24,
          ),
        ),
        title: Text(
          category.displayName,
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 16,
          ),
        ),
        subtitle: Text(
          category.isDefault ? 'expenses_category_system_protected'.trParams({'name': category.nom}) : 'expenses_category_system_name'.trParams({'name': category.nom}),
          style: TextStyle(
            fontSize: 12,
            color: Colors.grey.shade600,
          ),
        ),
        // Catégorie système : ni modifiée, ni fusionnée, ni supprimée (l'application s'appuie sur son nom technique)
        trailing: category.isDefault
            ? Tooltip(message: 'expenses_category_system_tooltip'.tr, child: Icon(Icons.lock_outline, color: Colors.grey.shade500))
            : PopupMenuButton<String>(
          onSelected: (value) {
            switch (value) {
              case 'edit':
                _showEditDialog(category, controller);
                break;
              case 'merge':
                _showMergeDialog(category, controller);
                break;
              case 'delete':
                _showDeleteDialog(category, controller);
                break;
            }
          },
          itemBuilder: (context) => [
            PopupMenuItem(
              value: 'edit',
              child: ListTile(
                leading: const Icon(Icons.edit),
                title: Text('edit'.tr),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: 'merge',
              child: ListTile(
                leading: const Icon(Icons.call_merge),
                title: Text('expenses_category_merge'.tr),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: 'delete',
              child: ListTile(
                leading: const Icon(Icons.delete, color: Colors.red),
                title: Text('delete'.tr, style: const TextStyle(color: Colors.red)),
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showEditDialog(ExpenseCategory category, ExpenseCategoryController controller) {
    final nomController = TextEditingController(text: category.displayName);
    final formKey = GlobalKey<FormState>();

    Get.dialog(
      AlertDialog(
        title: Text('expenses_category_edit'.tr),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: nomController,
                decoration: InputDecoration(
                  labelText: 'expenses_category_display_name'.tr,
                  border: const OutlineInputBorder(),
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'expenses_category_name_required'.tr;
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back(),
            child: Text('cancel'.tr),
          ),
          ElevatedButton(
            onPressed: () async {
              if (formKey.currentState!.validate()) {
                final request = UpdateExpenseCategoryRequest(
                  nom: nomController.text.trim(),
                  couleur: category.color,
                  estActif: category.isActive,
                );

                final success = await controller.updateCategory(category.id, request);
                if (success) {
                  Get.back();
                }
              }
            },
            child: Text('edit'.tr),
          ),
        ],
      ),
    );
  }

  /// Texte sans accents ni ponctuation, pour reconnaître une catégorie « paiement fournisseur » écrite à la main
  String _normaliser(String s) => s.toLowerCase().replaceAll(RegExp(r'[éèêë]'), 'e').replaceAll(RegExp(r'[àâä]'), 'a').replaceAll(RegExp(r'[^a-z ]'), ' ');

  void _showMergeDialog(ExpenseCategory category, ExpenseCategoryController controller) {
    // Cibles possibles : les autres catégories actives
    final cibles = controller.categories.where((c) => c.id != category.id && c.isActive).toList();
    if (cibles.isEmpty) return;

    // Une catégorie qui ressemble à « paiement fournisseur » est proposée vers la catégorie système du même nom
    final texte = _normaliser('${category.nom} ${category.displayName}');
    final ressembleAuReglement = texte.contains('fournisseur') && (texte.contains('paiement') || texte.contains('reglement'));
    ExpenseCategory? choisie;
    if (ressembleAuReglement) {
      for (final c in cibles) {
        if (c.nom == 'paiement_fournisseur') choisie = c;
      }
    }

    Get.dialog(
      StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text('expenses_category_merge_title'.trParams({'name': category.displayName})),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('expenses_category_merge_info'.trParams({'name': category.displayName})),
                const SizedBox(height: 12),
                DropdownButtonFormField<ExpenseCategory>(
                  value: choisie,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: 'expenses_category_merge_target'.tr, border: const OutlineInputBorder()),
                  items: cibles.map((c) => DropdownMenuItem(value: c, child: Text(c.displayName))).toList(),
                  onChanged: (c) => setState(() => choisie = c),
                ),
                if (choisie?.nom == 'paiement_fournisseur') ...[
                  const SizedBox(height: 10),
                  Text('expenses_category_merge_supplier_hint'.tr, style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Get.back(), child: Text('cancel'.tr)),
            ElevatedButton(
              onPressed: choisie == null
                  ? null
                  : () async {
                      final cible = choisie!;
                      final ok = await controller.mergeCategory(category.id, cible.id, cible.displayName);
                      if (ok) Get.back();
                    },
              child: Text('expenses_category_merge_confirm'.tr),
            ),
          ],
        ),
      ),
    );
  }

  void _showDeleteDialog(ExpenseCategory category, ExpenseCategoryController controller) {
    Get.dialog(
      AlertDialog(
        title: Text('expenses_category_delete'.tr),
        content: Text('expenses_category_delete_confirm'.trParams({'name': category.displayName})),
        actions: [
          TextButton(
            onPressed: () => Get.back(),
            child: Text('cancel'.tr),
          ),
          ElevatedButton(
            onPressed: () async {
              final success = await controller.deleteCategory(category.id);
              if (success) {
                Get.back();
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: Text('delete'.tr),
          ),
        ],
      ),
    );
  }
}
