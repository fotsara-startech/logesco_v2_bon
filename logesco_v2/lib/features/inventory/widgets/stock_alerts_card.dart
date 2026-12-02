import '../../../core/utils/quantity_utils.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../models/stock_model.dart';

class StockAlertsCard extends StatelessWidget {
  final List<Stock> alerts;

  const StockAlertsCard({
    Key? key,
    required this.alerts,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    if (alerts.isEmpty) {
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

    return ListView.builder(
      padding: const EdgeInsets.all(8),
      itemCount: alerts.length,
      itemBuilder: (context, index) {
        final stock = alerts[index];
        return StockAlertItem(stock: stock);
      },
    );
  }
}

class StockAlertItem extends StatelessWidget {
  final Stock stock;

  const StockAlertItem({
    Key? key,
    required this.stock,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final product = stock.produit;
    final isOutOfStock = stock.quantiteDisponible == 0;
    final urgencyLevel = _getUrgencyLevel();

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      color: _getCardColor(urgencyLevel),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: _getIconColor(urgencyLevel),
          child: Icon(
            isOutOfStock ? Icons.error : Icons.warning,
            color: Colors.white,
            size: 20,
          ),
        ),
        title: Text(
          product?.nom ?? 'pdf_unknown_product'.tr,
          style: const TextStyle(fontWeight: FontWeight.w500),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (product?.reference != null)
              Text(
                'inventory_ref_2'.trParams({'reference': '${product!.reference}'}),
                style: TextStyle(
                  color: Colors.grey[600],
                  fontSize: 12,
                ),
              ),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(
                  Icons.inventory,
                  size: 14,
                  color: Colors.grey[600],
                ),
                const SizedBox(width: 4),
                Text(
                  'inventory_stock_actuel_2'.trParams({'quantiteDisponible': formatQty(stock.quantiteDisponible)}),
                  style: TextStyle(
                    color: Colors.grey[600],
                    fontSize: 12,
                  ),
                ),
                const SizedBox(width: 12),
                Icon(
                  Icons.trending_down,
                  size: 14,
                  color: Colors.grey[600],
                ),
                const SizedBox(width: 4),
                Text(
                  'Seuil: ${product?.seuilStockMinimum ?? 0}',
                  style: TextStyle(
                    color: Colors.grey[600],
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            _buildUrgencyIndicator(urgencyLevel),
          ],
        ),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _buildAlertChip(isOutOfStock),
            const SizedBox(height: 4),
            Text(
              _getTimeAgo(stock.derniereMaj),
              style: TextStyle(
                fontSize: 10,
                color: Colors.grey[500],
              ),
            ),
          ],
        ),
        onTap: () => _showStockActions(context),
      ),
    );
  }

  AlertUrgency _getUrgencyLevel() {
    final product = stock.produit;
    if (product == null) return AlertUrgency.medium;

    if (stock.quantiteDisponible == 0) {
      return AlertUrgency.critical;
    }

    final ratio = stock.quantiteDisponible / product.seuilStockMinimum;
    if (ratio <= 0.2) return AlertUrgency.high;
    if (ratio <= 0.5) return AlertUrgency.medium;
    return AlertUrgency.low;
  }

  Color _getCardColor(AlertUrgency urgency) {
    switch (urgency) {
      case AlertUrgency.critical:
        return Colors.red.withOpacity(0.05);
      case AlertUrgency.high:
        return Colors.orange.withOpacity(0.05);
      case AlertUrgency.medium:
        return Colors.yellow.withOpacity(0.05);
      case AlertUrgency.low:
        return Colors.blue.withOpacity(0.05);
    }
  }

  Color _getIconColor(AlertUrgency urgency) {
    switch (urgency) {
      case AlertUrgency.critical:
        return Colors.red;
      case AlertUrgency.high:
        return Colors.orange;
      case AlertUrgency.medium:
        return Colors.yellow[700]!;
      case AlertUrgency.low:
        return Colors.blue;
    }
  }

  Widget _buildUrgencyIndicator(AlertUrgency urgency) {
    String label;
    Color color;

    switch (urgency) {
      case AlertUrgency.critical:
        label = 'inventory_critique_rupture_stock'.tr;
        color = Colors.red;
        break;
      case AlertUrgency.high:
        label = 'inventory_urgent_stock_tres_faible'.tr;
        color = Colors.orange;
        break;
      case AlertUrgency.medium:
        label = 'inventory_attention_stock_faible'.tr;
        color = Colors.yellow[700]!;
        break;
      case AlertUrgency.low:
        label = 'inventory_info_approche_seuil'.tr;
        color = Colors.blue;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  Widget _buildAlertChip(bool isOutOfStock) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: isOutOfStock ? Colors.red : Colors.orange,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        isOutOfStock ? 'RUPTURE' : 'ALERTE',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  String _getTimeAgo(DateTime date) {
    final difference = DateTime.now().difference(date);
    if (difference.inDays > 0) return 'time_ago_days'.trParams({'count': difference.inDays.toString()});
    if (difference.inHours > 0) return 'time_ago_hours'.trParams({'count': difference.inHours.toString()});
    if (difference.inMinutes > 0) return 'time_ago_minutes'.trParams({'count': difference.inMinutes.toString()});
    return 'time_just_now'.tr;
  }

  void _showStockActions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      builder: (context) => StockActionSheet(stock: stock),
    );
  }
}

class StockActionSheet extends StatelessWidget {
  final Stock stock;

  const StockActionSheet({
    Key? key,
    required this.stock,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            stock.produit?.nom ?? 'quick_billing_product'.tr,
            style: Theme.of(context).textTheme.titleLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          ListTile(
            leading: const Icon(Icons.add_circle, color: Colors.green),
            title: Text('stock_adjust'.tr),
            subtitle: Text('stock_adjust_quantity'.tr),
            onTap: () {
              Navigator.of(context).pop();
              _showAdjustmentDialog(context);
            },
          ),
          ListTile(
            leading: const Icon(Icons.shopping_cart, color: Colors.blue),
            title: Text('stock_order'.tr),
            subtitle: Text('stock_create_order'.tr),
            onTap: () {
              Navigator.of(context).pop();
              _showOrderDialog(context);
            },
          ),
          ListTile(
            leading: const Icon(Icons.history, color: Colors.orange),
            title: Text('stock_view_history'.tr),
            subtitle: Text('stock_view_movements'.tr),
            onTap: () {
              Navigator.of(context).pop();
              _showStockHistory(context);
            },
          ),
        ],
      ),
    );
  }

  void _showAdjustmentDialog(BuildContext context) {
    // TODO: Implémenter le dialogue d'ajustement
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('inventory_ajustement_stock_implementer'.tr)),
    );
  }

  void _showOrderDialog(BuildContext context) {
    // TODO: Implémenter le dialogue de commande
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('inventory_commande_approvisionnement_implementer'.tr)),
    );
  }

  void _showStockHistory(BuildContext context) {
    // TODO: Implémenter l'historique des mouvements
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('inventory_historique_mouvements_implementer'.tr)),
    );
  }
}

enum AlertUrgency {
  critical,
  high,
  medium,
  low,
}
