import '../../../core/utils/quantity_utils.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../controllers/inventory_getx_controller.dart';
import '../models/stock_model.dart';
import 'movement_filter_dialog.dart';
import 'stock_movements_sort_bar.dart';

/// Vue des mouvements de stock utilisant GetX
class StockMovementsGetxView extends GetView<InventoryGetxController> {
  const StockMovementsGetxView({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Barre d'outils pour les mouvements
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.grey.shade50,
            border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
          ),
          child: Row(
            children: [
              Text(
                'stock_movements_title'.tr,
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.filter_list),
                onPressed: () => Get.dialog(const MovementFilterDialog()),
                tooltip: 'stock_filter_movements'.tr,
              ),
            ],
          ),
        ),

        // Barre de tri
        const StockMovementsSortBar(),

        // Liste des mouvements
        Expanded(
          child: Obx(() {
            if (controller.isLoadingMovements.value && controller.movements.isEmpty) {
              return const Center(child: CircularProgressIndicator());
            }

            if (controller.movementsError.value.isNotEmpty && controller.movements.isEmpty) {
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
                      'inventory_erreur_3'.trParams({'value': '${controller.movementsError.value}'}),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: () => controller.loadMovements(refresh: true),
                      child: Text('stock_retry'.tr),
                    ),
                  ],
                ),
              );
            }

            if (controller.movements.isEmpty) {
              return Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.history,
                      size: 64,
                      color: Colors.grey,
                    ),
                    SizedBox(height: 16),
                    Text(
                      'stock_movements_no_found'.tr,
                      style: TextStyle(fontSize: 18),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'stock_movements_history'.tr,
                      style: TextStyle(color: Colors.grey),
                    ),
                  ],
                ),
              );
            }

            return RefreshIndicator(
              onRefresh: () => controller.loadMovements(refresh: true),
              child: ListView.builder(
                itemCount: controller.movements.length + (controller.hasMoreMovements.value ? 1 : 0),
                itemBuilder: (context, index) {
                  // Indicateur de chargement pour pagination
                  if (index == controller.movements.length) {
                    return Obx(() => controller.isLoadingMovements.value
                        ? const Padding(
                            padding: EdgeInsets.all(16),
                            child: Center(child: CircularProgressIndicator()),
                          )
                        : const SizedBox.shrink());
                  }

                  final movement = controller.movements[index];
                  return _buildMovementItem(movement);
                },
              ),
            );
          }),
        ),
      ],
    );
  }

  Widget _buildMovementItem(StockMovement movement) {
    final isPositive = movement.changementQuantite > 0;
    final typeColor = _getTypeColor(movement.typeMouvement);

    // Obtenir le stock actuel de la boutique concernée
    double stockActuel = 0;
    if (movement.boutiqueId != null && movement.produit?.stocksBoutiques != null) {
      // Chercher le stock de la boutique spécifique
      final stockBoutique = movement.produit!.stocksBoutiques!.firstWhereOrNull((s) => s.boutiqueId == movement.boutiqueId);
      stockActuel = stockBoutique?.quantiteDisponible ?? 0;
    } else {
      // Utiliser le stock global si pas de boutique spécifique
      stockActuel = movement.produit?.stockActuel ?? 0;
    }

    // Utiliser directement les snapshots stockInitial et stockFinal du mouvement
    // Si non disponibles (mouvements historiques), calculer par fallback
    final stockInitial = movement.stockInitial > 0 || movement.stockFinal > 0 ? movement.stockInitial : (stockActuel - movement.changementQuantite);

    final stockFinal = movement.stockInitial > 0 || movement.stockFinal > 0 ? movement.stockFinal : stockActuel;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: typeColor.withOpacity(0.1),
          child: Icon(
            _getTypeIcon(movement.typeMouvement),
            color: typeColor,
          ),
        ),
        title: Text(
          movement.produit?.nom ?? 'inventory_produit_2'.trParams({'produitId': '${movement.produitId}'}),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (movement.produit?.reference != null) Text('inventory_ref'.trParams({'reference': '${movement.produit!.reference}'})),
            Text('Type: ${_getTypeLabel(movement.typeMouvement)}'),
            Text('inventory_date_2'.trParams({'dateMouvement': '${_formatDate(movement.dateMouvement)}'})),
            const SizedBox(height: 4),
            // Affichage du stock initial ' changement ' stock final
            Row(
              children: [
                Text(
                  'inventory_stock_3'.tr,
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey[700],
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  formatQty(stockInitial),
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey[700],
                  ),
                ),
                Icon(
                  Icons.arrow_forward,
                  size: 12,
                  color: Colors.grey[500],
                ),
                Text(
                  '${isPositive ? '+' : ''}${formatQty(movement.changementQuantite)}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: isPositive ? Colors.green : Colors.red,
                  ),
                ),
                Icon(
                  Icons.arrow_forward,
                  size: 12,
                  color: Colors.grey[500],
                ),
                Text(
                  formatQty(stockFinal),
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.blue[700],
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            if (movement.notes != null && movement.notes!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Notes: ${movement.notes!.tr}'),
              ),
          ],
        ),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '${isPositive ? '+' : ''}${formatQty(movement.changementQuantite)}',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: isPositive ? Colors.green : Colors.red,
              ),
            ),
            Text(
              'inventory_qte'.trParams({'abs': '${movement.changementQuantite.abs()}'}),
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey[600],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _getTypeColor(String type) {
    switch (type.toLowerCase()) {
      case 'achat':
      case 'approvisionnement':
        return Colors.green;
      case 'vente':
        return Colors.blue;
      case 'ajustement':
        return Colors.orange;
      case 'retour':
        return Colors.purple;
      case 'perte':
      case 'casse':
        return Colors.red;
      default:
        return Colors.grey;
    }
  }

  IconData _getTypeIcon(String type) {
    switch (type.toLowerCase()) {
      case 'achat':
      case 'approvisionnement':
        return Icons.add_shopping_cart;
      case 'vente':
        return Icons.point_of_sale;
      case 'ajustement':
        return Icons.tune;
      case 'retour':
        return Icons.keyboard_return;
      case 'perte':
      case 'casse':
        return Icons.error;
      default:
        return Icons.swap_horiz;
    }
  }

  String _getTypeLabel(String type) {
    switch (type.toLowerCase()) {
      case 'achat':
        return 'plain_purchase'.tr;
      case 'approvisionnement':
        return 'plain_supply'.tr;
      case 'vente':
        return 'inventory_movement_sale'.tr;
      case 'ajustement':
        return 'plain_adjustment'.tr;
      case 'retour':
        return 'plain_return'.tr;
      case 'perte':
        return 'Perte';
      case 'casse':
        return 'Casse';
      default:
        return type;
    }
  }

  String _formatDate(DateTime date) {
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }
}
