import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../models/customer.dart';
import '../controllers/customer_controller.dart';
import '../services/statement_pdf_service.dart';
import '../../accounts/models/account.dart';
import '../../accounts/widgets/unpaid_sales_selector_dialog.dart';
import '../../accounts/widgets/credit_sales_list_dialog.dart';
import '../../accounts/widgets/customer_sales_payments_dialog.dart';
import '../../financial_movements/controllers/financial_movement_controller.dart';
import '../../../core/services/cash_register_refresh_service.dart';
import '../../cash_registers/controllers/cash_session_controller.dart';
import '../../../core/utils/snackbar_helper.dart';
import '../../../core/services/permission_service.dart';
import '../../../shared/widgets/date_filter_bar.dart';
import '../../printing/controllers/printing_controller.dart';
import '../../printing/models/print_format.dart';

/// Vue du compte client - SOLUTION 2: Système centralisé
///
/// Affiche le solde du compte et l'historique des transactions
/// C'est la source de vérité pour les dettes du client
class CustomerAccountView extends StatefulWidget {
  const CustomerAccountView({super.key});

  @override
  State<CustomerAccountView> createState() => _CustomerAccountViewState();
}

class _CustomerAccountViewState extends State<CustomerAccountView> {
  final CustomerController _controller = Get.find<CustomerController>();
  Customer? _customer;

  // Variables pour le filtre de dates
  PeriodFilter _selectedPeriod = PeriodFilter.all;
  DateTimeRange? _customRange;

  @override
  void initState() {
    super.initState();
    _customer = Get.arguments as Customer?;
    if (_customer != null) {
      // Vérifier la permission accounts.READ
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!PermissionService.to.hasPermission('accounts', 'READ')) {
          Get.back();
          SnackbarHelper.error('error_forbidden'.tr);
          return;
        }
        _loadTransactions();
      });
    }
  }

  Future<void> _loadTransactions() async {
    await _controller.loadCustomerTransactions(_customer!.id);
  }

  // Méthode pour obtenir les transactions filtrées
  List<dynamic> _getFilteredTransactions() {
    return DateFilterHelper.filterByDate(
      _controller.customerTransactions.toList(),
      (transaction) => transaction.dateTransaction,
      _selectedPeriod,
      _customRange,
    );
  }

  // Méthode pour calculer le solde filtré
  double _calculateFilteredBalance() {
    final filteredTransactions = _getFilteredTransactions();
    if (filteredTransactions.isEmpty) return 0.0;
    return filteredTransactions.first.soldeApres;
  }

  // Méthode pour changer la période
  void _onPeriodChanged(PeriodFilter period) {
    setState(() {
      _selectedPeriod = period;
      if (period != PeriodFilter.custom) {
        _customRange = null;
      }
    });
  }

  // Méthode pour sélectionner une période personnalisée
  Future<void> _pickCustomRange() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: now,
      initialDateRange: _customRange ??
          DateTimeRange(
            start: now.subtract(const Duration(days: 30)),
            end: now,
          ),
    );
    if (range != null) {
      setState(() {
        _customRange = range;
        _selectedPeriod = PeriodFilter.custom;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_customer == null) {
      return Scaffold(
        appBar: AppBar(title: Text('error'.tr)),
        body: Center(child: Text('customers_not_found'.tr)),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text('customers_account'.trParams({'name': _customer!.nomComplet})),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadTransactions,
            tooltip: 'refresh'.tr,
          ),
        ],
      ),
      body: Obx(() {
        if (_controller.isLoading.value) {
          return const Center(child: CircularProgressIndicator());
        }

        return RefreshIndicator(
          onRefresh: _loadTransactions,
          child: Column(
            children: [
              _buildAccountSummary(),
              const Divider(height: 1),
              // Barre de filtre de dates
              DateFilterBar(
                selectedPeriod: _selectedPeriod,
                customRange: _customRange,
                onPeriodChanged: _onPeriodChanged,
                onCustomRangePick: _pickCustomRange,
              ),
              const Divider(height: 1),
              Expanded(child: _buildTransactionsList()),
            ],
          ),
        );
      }),
    );
  }

  Widget _buildAccountSummary() {
    // Utiliser le solde filtré au lieu du solde global
    double solde = _calculateFilteredBalance();

    final bool aDette = solde < 0;
    final double montantDette = aDette ? -solde : 0.0;
    final double creditDisponible = !aDette ? solde : 0.0;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: aDette ? [Colors.red.shade400, Colors.red.shade600] : [Colors.green.shade400, Colors.green.shade600],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'customers_account_balance'.tr,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${solde.toStringAsFixed(0)} FCFA',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  aDette ? '${'customers_has_debt'.tr}: ${montantDette.toStringAsFixed(0)} FCFA' : '${'customers_available_credit'.tr}: ${creditDisponible.toStringAsFixed(0)} FCFA',
                  style: TextStyle(
                    color: Colors.white.withAlpha(230),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          // Boutons d'action compacts
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (aDette)
                ElevatedButton.icon(
                  onPressed: () => _showPaymentDialog(montantDette),
                  icon: const Icon(Icons.payment, size: 18),
                  label: Text('customers_pay_debt'.tr),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.red.shade700,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                ),
              if (aDette) const SizedBox(width: 8),
              if (aDette)
                OutlinedButton.icon(
                  onPressed: () => showDialog(
                    context: context,
                    builder: (context) => CreditSalesListDialog(
                      clientId: _customer!.id,
                      clientName: _customer!.nomComplet,
                    ),
                  ),
                  icon: const Icon(Icons.receipt_long, size: 18, color: Colors.white),
                  label: Text('customers_credit_sales_button'.tr, style: const TextStyle(color: Colors.white)),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.white),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                ),
              if (aDette) const SizedBox(width: 8),
              // Toutes les ventes du client avec le détail de leur règlement (avance, espèces, reste dû)
              OutlinedButton.icon(
                onPressed: () => showDialog(
                  context: context,
                  builder: (context) => CustomerSalesPaymentsDialog(
                    clientId: _customer!.id,
                    clientName: _customer!.nomComplet,
                  ),
                ),
                icon: const Icon(Icons.receipt, size: 18, color: Colors.white),
                label: Text('customers_sales_payments_button'.tr, style: const TextStyle(color: Colors.white)),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Colors.white),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: _showDepositDialog,
                icon: const Icon(Icons.savings_outlined, size: 18),
                label: Text('customers_deposit_button'.tr),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: aDette ? Colors.red.shade700 : Colors.green.shade700,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: _printTransactions,
                icon: const Icon(Icons.print, color: Colors.white),
                tooltip: 'print'.tr,
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white.withAlpha(51),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard(String label, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.2),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 24),
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTransactionsList() {
    // Utiliser les transactions filtrées
    final filteredTransactions = _getFilteredTransactions();

    if (filteredTransactions.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.receipt_long, size: 64, color: Colors.grey),
            const SizedBox(height: 16),
            Text(
              _selectedPeriod == PeriodFilter.all ? 'customers_no_transactions'.tr : 'customers_aucune_transaction_periode'.tr,
              style: const TextStyle(fontSize: 16, color: Colors.grey),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: filteredTransactions.length,
      itemBuilder: (context, index) {
        final transaction = filteredTransactions[index];
        return _buildTransactionItem(transaction);
      },
    );
  }

  Widget _buildTransactionItem(dynamic transaction) {
    final bool isCredit = transaction.typeTransaction.contains('paiement') || transaction.typeTransaction == 'depot';
    final IconData icon = isCredit ? Icons.add_circle : Icons.remove_circle;
    final Color color = isCredit ? Colors.green : Colors.red;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: color.withOpacity(0.1),
          child: Icon(icon, color: color),
        ),
        title: Text(
          _getTransactionTypeLabel(transaction.typeTransaction),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(transaction.description ?? ''),
            const SizedBox(height: 4),
            Text(
              _formatDate(transaction.dateTransaction),
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '${isCredit ? '+' : '-'}${transaction.montant.toStringAsFixed(0)} FCFA',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: color,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Solde: ${transaction.soldeApres.toStringAsFixed(0)} FCFA',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  String _getTransactionTypeLabel(String type) {
    switch (type) {
      case 'achat_comptant':
        return 'plain_cash_purchase'.tr;
      case 'achat_credit':
        return 'customers_credit_purchase'.tr;
      case 'paiement':
        return 'plain_payment'.tr;
      case 'paiement_dette':
        return 'customers_debt_payment'.tr;
      case 'depot':
        return 'plain_supply'.tr;
      case 'credit':
        return 'sales_payment_credit'.tr;
      case 'debit':
        return 'customers_debit'.tr;
      default:
        return type;
    }
  }

  String _formatDate(DateTime date) {
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year} à ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  /// Dialogue d'approvisionnement du compte (dépôt d'avance en espèces)
  void _showDepositDialog() {
    final amountController = TextEditingController();
    final noteController = TextEditingController();
    final double soldeActuel = _calculateFilteredBalance();

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          final montant = double.tryParse(amountController.text.replaceAll(' ', '')) ?? 0;
          final detteReglee = (soldeActuel < 0 && montant > 0) ? (montant < -soldeActuel ? montant : -soldeActuel) : 0.0;
          final nouveauSolde = soldeActuel + montant;

          return AlertDialog(
            title: Row(
              children: [
                Icon(Icons.savings_outlined, color: Colors.green.shade700),
                const SizedBox(width: 8),
                Expanded(child: Text('customers_deposit_dialog_title'.tr)),
              ],
            ),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_customer?.nomComplet ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    const SizedBox(height: 4),
                    Text(
                      soldeActuel < 0
                          ? 'customers_current_debt_amount'.trParams({'amount': (-soldeActuel).toStringAsFixed(0)})
                          : soldeActuel > 0
                              ? 'customers_current_advance_amount'.trParams({'amount': soldeActuel.toStringAsFixed(0)})
                              : 'customers_zero_balance'.tr,
                      style: TextStyle(color: soldeActuel < 0 ? Colors.red.shade700 : Colors.grey.shade700),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: amountController,
                      autofocus: true,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'customers_deposit_amount_label'.tr,
                        suffixText: 'FCFA',
                        border: const OutlineInputBorder(),
                      ),
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: noteController,
                      decoration: InputDecoration(
                        labelText: 'customers_note_optional'.tr,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    if (montant > 0) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.green.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.green.shade200),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (detteReglee > 0) Text('customers_debt_settled'.trParams({'amount': detteReglee.toStringAsFixed(0)})),
                            if (nouveauSolde > 0)
                              Text('customers_advance_available_after'.trParams({'amount': nouveauSolde.toStringAsFixed(0)}),
                                  style: TextStyle(fontWeight: FontWeight.bold, color: Colors.green.shade800)),
                            if (nouveauSolde < 0)
                              Text('customers_remaining_debt'.trParams({'amount': (-nouveauSolde).toStringAsFixed(0)}), style: TextStyle(color: Colors.red.shade700)),
                            if (nouveauSolde == 0) Text('customers_account_will_be_settled'.tr),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text('cancel'.tr)),
              ElevatedButton.icon(
                onPressed: montant > 0
                    ? () async {
                        Navigator.of(dialogContext).pop();
                        await _processDeposit(montant, noteController.text.trim());
                      }
                    : null,
                icon: const Icon(Icons.check_circle),
                label: Text('customers_save_deposit'.tr),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Enregistre le dépôt puis rafraîchit l'historique et la caisse
  Future<void> _processDeposit(double montant, String note) async {
    final result = await _controller.depositToCustomerAccount(_customer!.id, montant, description: note.isEmpty ? null : note);
    if (result == null) return;

    await _loadTransactions();

    try {
      if (Get.isRegistered<FinancialMovementController>()) {
        await Get.find<FinancialMovementController>().refreshMovements();
      }
    } catch (_) {}
    try {
      await CashRegisterRefreshService().refreshCashRegisters();
    } catch (_) {}
    // L'argent déposé est entré en caisse : le solde du tableau de bord suit tout de suite
    await _refreshCashSessionBalance(montant);

    // Proposer d'imprimer un reçu
    _showPrintDepositReceiptDialog(montant, note);
  }

  /// Met à jour le solde de la caisse ouverte (tableau de bord) après une entrée d'argent.
  /// Affichage immédiat avec le montant, puis valeur exacte rechargée depuis le serveur.
  Future<void> _refreshCashSessionBalance(double entree) async {
    if (!Get.isRegistered<CashSessionController>()) return;
    final session = Get.find<CashSessionController>();
    if (entree > 0) session.addToCurrentBalance(entree);
    await session.refreshActiveSessionSilently();
  }

  /// Affiche le dialogue pour imprimer le reçu d'approvisionnement
  void _showPrintDepositReceiptDialog(double montant, String note) {
    PrintFormat selectedFormat = PrintFormat.thermal;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Row(
            children: [
              Icon(Icons.receipt, color: Colors.blue.shade700),
              const SizedBox(width: 8),
              Text('sales_print_receipt'.tr),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'customers_print_receipt_question'.tr,
                style: const TextStyle(fontSize: 16),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  children: [
                    Text(
                      'accounts_account_name_client'.trParams({'name': _customer?.nomComplet ?? ''}),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text('customers_receipt_amount'.trParams({'amount': montant.toStringAsFixed(0)})),
                    if (note.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('customers_receipt_note'.trParams({'note': note})),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              // Sélecteur de format d'impression
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.grey.shade300),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'customers_print_format_label'.tr,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<PrintFormat>(
                      value: selectedFormat,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                      items: [
                        DropdownMenuItem(value: PrintFormat.thermal, child: Text('customers_format_thermal'.tr)),
                        const DropdownMenuItem(value: PrintFormat.a4, child: Text('A4')),
                        const DropdownMenuItem(value: PrintFormat.a5, child: Text('A5')),
                        DropdownMenuItem(value: PrintFormat.matriciel, child: Text('customers_format_matrix'.tr)),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() {
                            selectedFormat = value;
                          });
                        }
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text('skip'.tr),
            ),
            ElevatedButton.icon(
              onPressed: () async {
                Navigator.of(context).pop();
                await _printDepositReceipt(montant, note, selectedFormat);
              },
              icon: const Icon(Icons.print),
              label: Text('print'.tr),
            ),
          ],
        ),
      ),
    );
  }

  /// Imprime le reçu d'approvisionnement
  Future<void> _printDepositReceipt(double montant, String note, PrintFormat format) async {
    try {
      final printingController = Get.find<PrintingController>();

      // Récupérer le solde actuel (avant le dépôt, c'est le solde final calculé)
      final currentBalance = _calculateFilteredBalance();
      final initialBalance = currentBalance - montant; // Solde avant le dépôt
      final finalBalance = currentBalance; // Solde après le dépôt

      final success = await printingController.generateDepositReceipt(
        clientId: _customer!.id,
        customer: _customer!,
        depositAmount: montant,
        initialBalance: initialBalance,
        finalBalance: finalBalance,
        note: note.isEmpty ? null : note,
        format: format,
      );

      if (success) {
        SnackbarHelper.success('customers_receipt_print_success'.tr);
      }
    } catch (e) {
      print('❌ Erreur lors de l\'impression du reçu: $e');
      SnackbarHelper.error('customers_receipt_print_error'.trParams({'error': '$e'}));
    }
  }

  /// Affiche le dialogue de paiement de dette
  void _showPaymentDialog(double montantDette) {
    final amountController = TextEditingController();
    final descriptionController = TextEditingController();
    UnpaidSale? selectedSale;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text('customers_pay_debt_dialog_title'.tr),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'customers_current_debt'.trParams({'amount': montantDette.toStringAsFixed(0)}),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.red.shade700,
                  ),
                ),
                const SizedBox(height: 16),

                // Sélection obligatoire d'une vente
                Text(
                  'customers_select_sale'.tr,
                  style: const TextStyle(
                    fontWeight: FontWeight.w500,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 8),
                ElevatedButton.icon(
                  onPressed: () async {
                    final result = await showDialog<Map<String, dynamic>>(
                      context: context,
                      builder: (context) => UnpaidSalesSelectorDialog(
                        clientId: _customer!.id,
                        onSaleSelected: (sale, montant) {
                          Navigator.pop(context, {
                            'sale': sale,
                            'montant': montant,
                          });
                        },
                      ),
                    );

                    if (result != null) {
                      setState(() {
                        selectedSale = result['sale'] as UnpaidSale;
                        amountController.text = (result['montant'] as double).toStringAsFixed(0);
                        descriptionController.text = 'customers_debt_payment_with_ref'.trParams({'reference': selectedSale!.reference});
                      });
                    }
                  },
                  icon: const Icon(Icons.receipt_long),
                  label: Text(selectedSale == null ? 'customers_select_sale_button'.tr : 'customers_sale_selected'.trParams({'reference': selectedSale!.reference})),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 48),
                    backgroundColor: selectedSale == null ? Colors.blue : Colors.green,
                  ),
                ),
                if (selectedSale != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.blue.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.blue.withOpacity(0.3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'customers_sale_selected'.trParams({'reference': selectedSale!.reference}),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        Text('customers_sale_date'.trParams({'date': selectedSale!.dateVenteFormatted})),
                        Text('customers_sale_total'.trParams({'amount': selectedSale!.montantTotalFormatted})),
                        Text('customers_sale_paid'.trParams({'amount': selectedSale!.montantPayeFormatted})),
                        Text(
                          'customers_sale_remaining'.trParams({'amount': selectedSale!.montantRestantFormatted}),
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Colors.red,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),

                TextField(
                  controller: amountController,
                  decoration: InputDecoration(
                    labelText: 'customers_amount_to_pay'.tr,
                    suffixText: 'FCFA',
                    border: const OutlineInputBorder(),
                    helperText: 'customers_partial_payment_hint'.tr,
                  ),
                  keyboardType: TextInputType.number,
                  enabled: selectedSale != null,
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: descriptionController,
                  decoration: InputDecoration(
                    labelText: 'customers_description_optional'.tr,
                    border: const OutlineInputBorder(),
                  ),
                  maxLines: 2,
                  enabled: selectedSale != null,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text('cancel'.tr),
            ),
            ElevatedButton.icon(
              onPressed: selectedSale == null
                  ? null
                  : () {
                      print('');
                      print('  - selectedSale: ${selectedSale?.reference}');
                      print('  - amountController.text: ${amountController.text}');
                      print('  - descriptionController.text: ${descriptionController.text}');

                      print(' [Dialog] Validation OK, appel de _processPayment');
                      _processPayment(
                        amountController.text,
                        descriptionController.text,
                        selectedSale,
                      );
                    },
              icon: const Icon(Icons.check),
              label: Text('customers_confirm_payment'.tr),
            ),
          ],
        ),
      ),
    );
  }

  /// Traite le paiement de la dette
  Future<void> _processPayment(String amountText, String description, UnpaidSale? selectedSale) async {
    print('');
    print('  - amountText: $amountText');
    print('  - description: $description');
    print('  - selectedSale: ${selectedSale?.reference}');

    // Vérifier qu'une vente est sélectionnée (obligatoire)
    if (selectedSale == null) {
      print(' [_processPayment] Aucune vente sélectionnée');
      SnackbarHelper.error('customers_select_sale_error'.tr);
      return;
    }

    final amount = double.tryParse(amountText);

    if (amount == null || amount <= 0) {
      print(' [_processPayment] Montant invalide');
      SnackbarHelper.error('customers_invalid_amount'.tr);
      return;
    }

    print(' [_processPayment] Montant valide: $amount');
    Navigator.of(context).pop(); // Fermer le dialogue

    // Payer la vente spécifique sélectionnée
    print(' [_processPayment] Appel payCustomerDebtForSale');
    print('  - customerId: ${_customer!.id}');
    print('  - amount: $amount');
    print('  - venteId: ${selectedSale.id}');

    final success = await _controller.payCustomerDebtForSale(
      _customer!.id,
      amount,
      selectedSale.id,
      description: description.isEmpty ? 'Paiement Dette (Vente #${selectedSale.reference})' : description,
    );

    print('');

    if (success) {
      print(' [_processPayment] Paiement réussi, rechargement des transactions');

      // Recharger les transactions du client
      await _loadTransactions();

      // Rafraîchir le cache des mouvements financiers si le contrôleur existe
      print('');
      try {
        if (Get.isRegistered<FinancialMovementController>()) {
          final financialController = Get.find<FinancialMovementController>();
          await financialController.refreshMovements();
          print(' [_processPayment] Cache des mouvements financiers rafraîchi');
        } else {
          print('⚠️ [_processPayment] FinancialMovementController non enregistré');
        }
      } catch (e) {
        print('⚠️ [_processPayment] Erreur lors du rafraîchissement des mouvements: $e');
      }

      // Rafraîchir le solde de la caisse via le service singleton
      print('');
      try {
        final refreshService = CashRegisterRefreshService();
        await refreshService.refreshCashRegisters();
        await _refreshCashSessionBalance(amount);
        print(' [_processPayment] Solde de la caisse rafraîchi avec succès');
      } catch (e) {
        print('⚠️ [_processPayment] Erreur lors du rafraîchissement de la caisse: $e');
      }
    } else {
      print(' [_processPayment] Paiement échoué');
    }
  }

  /// Imprime les transactions du client
  Future<void> _printTransactions() async {
    if (_customer == null || _controller.customerTransactions.isEmpty) {
      SnackbarHelper.warning('customers_no_transactions_to_print'.tr);
      return;
    }

    // Afficher un dialogue de prévisualisation
    await _showPrintPreviewDialog();
  }

  /// Affiche le dialogue de prévisualisation avant impression
  Future<void> _showPrintPreviewDialog() async {
    // Calculer le solde actuel
    double solde = 0.0;
    if (_controller.customerTransactions.isNotEmpty) {
      solde = _controller.customerTransactions.first.soldeApres;
    }

    final bool aDette = solde < 0;
    final String soldeText = solde < 0 ? 'Dette: ${(-solde).toStringAsFixed(0)} FCFA' : 'customers_credit_fcfa'.trParams({'toStringAsFixed': '${solde.toStringAsFixed(0)}'});

    await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('customers_statement'.tr),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${'customers_name'.tr}: ${_customer!.nomComplet}',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 8),
              Text(
                soldeText,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: aDette ? Colors.red : Colors.green,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'customers_transaction_count'.trParams({'count': _controller.customerTransactions.length.toString()}),
                style: const TextStyle(fontSize: 14),
              ),
              const SizedBox(height: 8),
              const Divider(),
              const SizedBox(height: 8),
              Text(
                'customers_statement_includes'.tr,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text('customers_statement_client_info'.tr),
              Text('customers_statement_balance'.tr),
              Text('customers_statement_history'.tr),
              Text('customers_statement_datetime'.tr),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('cancel'.tr),
          ),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.of(context).pop();
              _generateAndPrintStatement();
            },
            icon: const Icon(Icons.print),
            label: Text('print'.tr),
          ),
        ],
      ),
    );
  }

  /// Génère et imprime le relevé de compte
  Future<void> _generateAndPrintStatement() async {
    try {
      // Afficher un indicateur de chargement
      Get.dialog(
        Center(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text('customers_generating_statement'.tr),
                ],
              ),
            ),
          ),
        ),
        barrierDismissible: false,
      );

      // Récupérer les données du relevé depuis l'API
      final statementData = await _controller.getCustomerStatement(_customer!.id);

      if (statementData == null) {
        throw Exception('customers_statement_error'.tr);
      }

      // Générer le PDF
      final pdfBytes = await StatementPdfService.generateStatementPDF(statementData);

      // Fermer le dialogue de chargement
      Get.back();

      // Sauvegarder le PDF
      final filename = 'releve_compte_${_customer!.nom}_${DateTime.now().millisecondsSinceEpoch}.pdf';
      final filePath = await StatementPdfService.saveAndOpenPDF(pdfBytes, filename);

      SnackbarHelper.success('customers_statement_success'.trParams({'path': filePath}));
    } catch (e) {
      if (Get.isDialogOpen ?? false) Get.back();
      SnackbarHelper.error('customers_statement_generation_error'.trParams({'error': e.toString()}));
    }
  }
}
