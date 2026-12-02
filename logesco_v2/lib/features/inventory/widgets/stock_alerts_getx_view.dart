import '../../../core/utils/quantity_utils.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../controllers/inventory_getx_controller.dart';
import '../models/stock_model.dart';

/// Vue des alertes de stock utilisant GetX
class StockAlertsGetxView extends GetView<InventoryGetxController> {
  const StockAlertsGetxView({super.key});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (controller.isLoadingAlerts.value && controller.stockAlerts.isEmpty) {
        return const Center(child: CircularProgressIndicator());
      }

      if (controller.alertsError.value.isNotEmpty && controller.stockAlerts.isEmpty) {
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.error_outline,
                size: 64,
                color: Colors.red[300],
              ),
              const SizedBox(height: 16),
              Text(
                'inventory_erreur_3'.trParams({'value': '${controller.alertsError.value}'}),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () => controller.loadStockAlerts(refresh: true),
                child: Text('roles_retry'.tr),
              ),
            ],
          ),
        );
      }

      if (controller.stockAlerts.isEmpty) {
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.check_circle_outline,
                size: 64,
                color: Colors.green,
              ),
              SizedBox(height: 16),
              Text(
                'stock_no_alerts'.tr,
                style: TextStyle(fontSize: 18),
              ),
              SizedBox(height: 8),
              Text(
                'stock_all_stocks_ok'.tr,
                style: TextStyle(color: Colors.grey),
              ),
            ],
          ),
        );
      }

      return RefreshIndicator(
        onRefresh: () => controller.loadStockAlerts(refresh: true),
        child: ListView.builder(
          itemCount: controller.stockAlerts.length + (controller.hasMoreAlerts.value ? 1 : 0),
          itemBuilder: (context, index) {
            // Indicateur de chargement pour pagination
            if (index == controller.stockAlerts.length) {
              return Obx(() => controller.isLoadingAlerts.value
                  ? const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : const SizedBox.shrink());
            }

            final stock = controller.stockAlerts[index];
            return _buildAlertItem(stock);
          },
        ),
      );
    });
  }

  Widget _buildAlertItem(Stock stock) {
    final product = stock.produit;
    final isOutOfStock = stock.quantiteDisponible == 0;
    final seuilMinimum = product?.seuilStockMinimum ?? 0;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: isOutOfStock ? Colors.red.withOpacity(0.1) : Colors.orange.withOpacity(0.1),
          child: Icon(
            isOutOfStock ? Icons.error : Icons.warning,
            color: isOutOfStock ? Colors.red : Colors.orange,
          ),
        ),
        title: Text(
          product?.nom ?? 'inventory_produit_2'.trParams({'produitId': '${stock.produitId}'}),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (product?.reference != null) Text('inventory_ref'.trParams({'reference': '${product!.reference}'})),
            Text('inventory_stock_actuel'.trParams({'quantiteDisponible': formatQty(stock.quantiteDisponible)})),
            Text('Seuil minimum: $seuilMinimum'),
            Text(
              isOutOfStock ? 'RUPTURE DE STOCK' : 'stock_alerts_low'.tr,
              style: TextStyle(
                color: isOutOfStock ? Colors.red[700] : Colors.orange[700],
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        trailing: IconButton(
          icon: const Icon(Icons.swap_horiz),
          onPressed: () => controller.goToStockMovement(stock),
          tooltip: 'inventory_mouvement_stock'.tr,
        ),
        onTap: () => controller.goToStockDetail(stock),
      ),
    );
  }
}
