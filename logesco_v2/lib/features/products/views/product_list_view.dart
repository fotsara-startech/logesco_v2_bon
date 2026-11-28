import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../../shared/widgets/loading_widget.dart';
import '../../../shared/widgets/error_widget.dart';
import '../../../core/widgets/permission_widget.dart';
import '../controllers/product_controller.dart';
import '../models/product.dart';
import '../widgets/product_card.dart';
import '../widgets/product_search_bar.dart';
import '../widgets/product_filter_bar.dart';
import '../widgets/product_price_alert.dart';
import '../widgets/trial_limit_banner.dart';
import '../widgets/product_sort_bar.dart';
import '../../decisions/widgets/decisions_alert.dart';
import '../../../core/routes/app_routes.dart';
import 'excel_import_export_page.dart';

/// Vue de la liste des produits
class ProductListView extends StatelessWidget {
  const ProductListView({super.key});

  @override
  Widget build(BuildContext context) {
    // Utiliser Get.put avec permanent=false pour créer une nouvelle instance à chaque accès
    // Cette vue crée sa propre instance du contrôleur pour éviter le partage d'état avec d'autres modules
    final controller = Get.isRegistered<ProductController>() ? Get.find<ProductController>() : Get.put(ProductController(), permanent: false);

    return Scaffold(
      appBar: AppBar(
        title: Text('product_list_title'.tr),
        elevation: 0,
        actions: [
          IconButton(
            onPressed: () => Get.toNamed(AppRoutes.categories),
            icon: const Icon(Icons.category),
            tooltip: 'product_list_categories'.tr,
          ),
          PermissionWidget(
            module: 'products',
            privilege: 'CREATE',
            child: PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              onSelected: (value) {
                switch (value) {
                  case 'import_export':
                    Get.to(() => const ExcelImportExportPage());
                    break;
                  case 'add_product':
                    controller.goToCreateProduct();
                    break;
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'import_export',
                  child: Row(
                    children: [
                      const Icon(Icons.import_export),
                      const SizedBox(width: 8),
                      Text('product_list_import_export'.tr),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'add_product',
                  child: Row(
                    children: [
                      const Icon(Icons.add),
                      const SizedBox(width: 8),
                      Text('product_list_add_product'.tr),
                    ],
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: controller.refreshProducts,
            icon: const Icon(Icons.refresh),
            tooltip: 'product_list_refresh'.tr,
          ),
        ],
      ),
      body: Column(
        children: [
          // Information mode développement
          // const DevModeInfo(),

          // Décisions à prendre sur le stock (invisible s'il n'y en a pas)
          const DecisionsAlert(),

          // Produits vendus moins cher que leur prix d'achat (invisible s'il n'y en a pas)
          Obx(() => ProductPriceAlert(
                count: controller.produitsAPerte.length,
                filtering: controller.filtrePrixAPerte.value,
                onToggle: controller.basculerFiltrePrixAPerte,
              )),

          // Période d'essai : compteur X / 20 produits (invisible hors essai)
          Obx(() => TrialLimitBanner(refreshKey: controller.products.length)),

          // Barre de recherche
          const ProductSearchBar(),

          // Barre de filtres
          const ProductFilterBar(),

          // Barre de tri
          const ProductSortBar(),

          // Liste des produits
          Expanded(
            child: Obx(() {
              if (controller.isLoading.value && controller.products.isEmpty) {
                return LoadingWidget(message: 'product_list_loading'.tr);
              }

              if (controller.hasError.value && controller.products.isEmpty) {
                return ErrorDisplayWidget(
                  message: controller.errorMessage.value,
                  onRetry: controller.refreshProducts,
                );
              }

              if (controller.products.isEmpty) {
                return _buildEmptyState(controller);
              }

              final displayProducts = controller.priceFilteredProducts;
              if (displayProducts.isEmpty) {
                return _buildEmptyState(controller);
              }

              return RefreshIndicator(
                onRefresh: controller.refreshProducts,
                child: _buildProductList(controller, displayProducts),
              );
            }),
          ),
        ],
      ),
      floatingActionButton: PermissionWidget(
        module: 'products',
        privilege: 'CREATE',
        child: FloatingActionButton(
          onPressed: controller.goToCreateProduct,
          tooltip: 'product_list_add_product'.tr,
          child: const Icon(Icons.add),
        ),
      ),
    );
  }

  /// Construit l'état vide
  Widget _buildEmptyState(ProductController controller) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.inventory_2_outlined,
            size: 64,
            color: Colors.grey[400],
          ),
          const SizedBox(height: 16),
          Text(
            controller.searchQuery.value.isNotEmpty || controller.selectedCategory.value.isNotEmpty ? 'product_list_no_results'.tr : 'product_list_empty'.tr,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w500,
              color: Colors.grey,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            controller.searchQuery.value.isNotEmpty || controller.selectedCategory.value.isNotEmpty ? 'product_list_no_results_subtitle'.tr : 'product_list_empty_subtitle'.tr,
            style: TextStyle(
              fontSize: 14,
              color: Colors.grey[600],
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          if (controller.searchQuery.value.isNotEmpty || controller.selectedCategory.value.isNotEmpty)
            ElevatedButton.icon(
              onPressed: controller.clearFilters,
              icon: const Icon(Icons.clear),
              label: Text('product_list_clear_filters'.tr),
            )
          else
            PermissionWidget(
              module: 'products',
              privilege: 'CREATE',
              child: ElevatedButton.icon(
                onPressed: controller.goToCreateProduct,
                icon: const Icon(Icons.add),
                label: Text('product_list_add_product'.tr),
              ),
            ),
        ],
      ),
    );
  }

  /// Construit la liste des produits
  Widget _buildProductList(ProductController controller, List<Product> products) {
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: products.length,
      itemBuilder: (context, index) {
        final product = products[index];
        return ProductCard(
          product: product,
          onTap: () => controller.goToProductDetail(product),
          onEdit: () => controller.goToEditProduct(product),
          onDelete: () => controller.deleteProduct(product),
          onToggleStatus: () => controller.toggleProductStatus(product),
        );
      },
    );
  }
}
