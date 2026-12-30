/**
 * Dialogue pour créer une nouvelle commande d'approvisionnement
 */

import '../../../core/utils/quantity_utils.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:logesco_v2/core/utils/snackbar_helper.dart';
import '../../products/models/product.dart';
import '../../suppliers/models/supplier.dart';
import '../../suppliers/controllers/supplier_controller.dart';
import '../../products/controllers/product_controller.dart';
import '../../inventory/services/inventory_service.dart';
import '../../../core/services/auth_service.dart';
import '../../../shared/constants/constants.dart';
import '../../../core/routes/app_routes.dart';
import '../controllers/procurement_controller.dart';

class CreateCommandeDialog extends StatefulWidget {
  final ProcurementController controller;

  const CreateCommandeDialog({
    Key? key,
    required this.controller,
  }) : super(key: key);

  @override
  State<CreateCommandeDialog> createState() => _CreateCommandeDialogState();
}

class _CreateCommandeDialogState extends State<CreateCommandeDialog> {
  final _formKey = GlobalKey<FormState>();
  final _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.controller.resetNouvelleCommande();
    // Définir la date de livraison par défaut à aujourd'hui + 7 jours
    widget.controller.dateLivraisonPrevue.value = DateTime.now().add(const Duration(days: 7));
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: Container(
        width: MediaQuery.of(context).size.width * 0.9,
        height: MediaQuery.of(context).size.height * 0.9,
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // En-tête
              Row(
                children: [
                  const Icon(Icons.add_shopping_cart, size: 28, color: Colors.blue),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'procurement_create_dialog_title'.tr,
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),

              const Divider(height: 32),

              // Contenu principal
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Colonne de gauche - Informations générales
                    Expanded(
                      flex: 1,
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Fournisseur
                            _buildFournisseurSection(),

                            const SizedBox(height: 24),

                            // Date de livraison
                            _buildDateLivraisonSection(),

                            const SizedBox(height: 24),

                            // Notes
                            _buildNotesSection(),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(width: 32),

                    // Colonne de droite - Produits
                    Expanded(
                      flex: 2,
                      child: _buildProduitsSection(),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // Boutons d'action
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Montant total
                  Obx(() => Text(
                        '${'procurement_total'.tr}: ${CurrencyConstants.formatAmount(widget.controller.montantTotalNouvelleCommande)}',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              color: Colors.green,
                              fontWeight: FontWeight.bold,
                            ),
                      )),

                  // Boutons
                  Row(
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text('cancel'.tr),
                      ),
                      const SizedBox(width: 12),
                      Obx(() => ElevatedButton(
                            onPressed: widget.controller.isCreating.value ? null : _creerCommande,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.blue,
                              foregroundColor: Colors.white,
                            ),
                            child: widget.controller.isCreating.value
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                                    ),
                                  )
                                : Text('procurement_create_order'.tr),
                          )),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFournisseurSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'procurement_supplier_required'.tr,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),
        Obx(() => Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(color: Colors.grey[300]!),
                borderRadius: BorderRadius.circular(8),
              ),
              child: widget.controller.fournisseurSelectionne.value != null
                  ? Row(
                      children: [
                        const Icon(Icons.business, color: Colors.green),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.controller.fournisseurSelectionne.value!.nom,
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              if (widget.controller.fournisseurSelectionne.value!.telephone != null)
                                Text(
                                  widget.controller.fournisseurSelectionne.value!.telephone!,
                                  style: TextStyle(color: Colors.grey[600], fontSize: 12),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => widget.controller.fournisseurSelectionne.value = null,
                          icon: const Icon(Icons.clear, color: Colors.red),
                        ),
                      ],
                    )
                  : InkWell(
                      onTap: _selectionnerFournisseur,
                      child: Row(
                        children: [
                          Icon(Icons.add, color: Colors.grey[600]),
                          const SizedBox(width: 8),
                          Text(
                            'procurement_select_supplier'.tr,
                            style: TextStyle(color: Colors.grey[600]),
                          ),
                        ],
                      ),
                    ),
            )),
      ],
    );
  }

  Widget _buildDateLivraisonSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'procurement_delivery_date'.tr,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),
        Obx(() => InkWell(
              onTap: _selectionnerDateLivraison,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.grey[300]!),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.calendar_today, color: Colors.blue),
                    const SizedBox(width: 8),
                    Text(
                      widget.controller.dateLivraisonPrevue.value != null ? _formatDate(widget.controller.dateLivraisonPrevue.value!) : 'procurement_select_date'.tr,
                    ),
                  ],
                ),
              ),
            )),
      ],
    );
  }

  Widget _buildNotesSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'procurement_notes'.tr,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),
        TextFormField(
          controller: _notesController,
          decoration: InputDecoration(
            hintText: 'procurement_notes_optional'.tr,
            border: const OutlineInputBorder(),
          ),
          maxLines: 3,
          onChanged: (value) => widget.controller.notes.value = value,
        ),
        Obx(() => SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('procurement_vat_recoverable'.tr),
              subtitle: Text('procurement_vat_recoverable_help'.tr, style: const TextStyle(fontSize: 12)),
              value: widget.controller.tvaRecuperable.value,
              onChanged: (v) => widget.controller.tvaRecuperable.value = v,
            )),
      ],
    );
  }

  Widget _buildProduitsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'procurement_products_required'.tr,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
            ),
            ElevatedButton.icon(
              onPressed: _ajouterProduit,
              icon: const Icon(Icons.add),
              label: Text('procurement_add_product'.tr),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green,
                foregroundColor: Colors.white,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: Colors.grey[300]!),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Obx(() {
              if (widget.controller.detailsCommande.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.inventory_2_outlined, size: 48, color: Colors.grey),
                      const SizedBox(height: 8),
                      Text(
                        'procurement_no_products_added'.tr,
                        style: const TextStyle(color: Colors.grey),
                      ),
                    ],
                  ),
                );
              }

              return ListView.builder(
                padding: const EdgeInsets.all(8),
                itemCount: widget.controller.detailsCommande.length,
                itemBuilder: (context, index) {
                  final detail = widget.controller.detailsCommande[index];
                  return _buildProduitItem(detail);
                },
              );
            }),
          ),
        ),
      ],
    );
  }

  Widget _buildProduitItem(DetailCommandeCreation detail) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    detail.produit.nom,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                  Text(
                    '${'procurement_ref'.tr}: ${detail.produit.reference}',
                    style: TextStyle(
                      color: Colors.grey[600],
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text(
                        '${'procurement_qty'.tr}: ${formatQty(detail.quantite)}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      const SizedBox(width: 16),
                      Text(
                        '${'procurement_price'.tr}: ${CurrencyConstants.formatAmount(detail.coutUnitaire)}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  CurrencyConstants.formatAmount(detail.montantTotal),
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.green,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      onPressed: () => _modifierProduit(detail),
                      icon: const Icon(Icons.edit, color: Colors.blue),
                      iconSize: 20,
                      tooltip: 'procurement_edit_product'.tr,
                    ),
                    IconButton(
                      onPressed: () => widget.controller.supprimerProduit(detail.produit.id),
                      icon: const Icon(Icons.delete, color: Colors.red),
                      iconSize: 20,
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _modifierProduit(DetailCommandeCreation detail) async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => _EditProductDialog(detail: detail),
    );

    if (result != null) {
      final quantity = (result['quantity'] as num).toDouble();
      final unitCost = result['unitCost'] as double;
      widget.controller.ajouterProduit(detail.produit, quantity, unitCost);
    }
  }

  void _selectionnerFournisseur() async {
    try {
      final supplierController = Get.find<SupplierController>();

      if (supplierController.suppliers.isEmpty) {
        await supplierController.loadSuppliers();
      }

      if (supplierController.suppliers.isEmpty) {
        SnackbarHelper.info('procurement_create_suppliers_first'.tr, title: 'procurement_no_supplier'.tr);
        return;
      }

      final selectedSupplier = await showDialog<Supplier>(
        context: context,
        builder: (context) => _SupplierSearchDialog(
          suppliers: supplierController.suppliers
              .fold<Map<int, Supplier>>({}, (map, s) {
                map[s.id] = s;
                return map;
              })
              .values
              .toList()
            ..sort((a, b) => a.nom.compareTo(b.nom)),
        ),
      );

      if (selectedSupplier != null) {
        widget.controller.fournisseurSelectionne.value = selectedSupplier;
      }
    } catch (e) {
      SnackbarHelper.error('${'error_load_failed'.tr}: $e');
    }
  }

  void _selectionnerDateLivraison() async {
    final date = await showDatePicker(
      context: context,
      initialDate: widget.controller.dateLivraisonPrevue.value ?? DateTime.now().add(const Duration(days: 7)),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );

    if (date != null) {
      widget.controller.dateLivraisonPrevue.value = date;
    }
  }

  void _ajouterProduit() async {
    try {
      final result = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (context) => _ProductSelectionDialog(),
      );

      if (result != null) {
        final product = result['product'] as Product;
        final quantity = (result['quantity'] as num).toDouble();
        final unitCost = result['unitCost'] as double;

        widget.controller.ajouterProduit(product, quantity, unitCost);
      }
    } catch (e) {
      SnackbarHelper.error('${'error_load_failed'.tr}: $e');
    }
  }

  Future<void> _creerCommande() async {
    if (_formKey.currentState?.validate() ?? false) {
      final success = await widget.controller.createCommande();
      if (success) {
        Navigator.of(context).pop();
      }
    }
  }

  String _formatDate(DateTime date) {
    final months = ['', 'janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
    return '${date.day.toString().padLeft(2, '0')} ${months[date.month]} ${date.year}';
  }
}

/// Dialogue pour sélectionner un produit avec recherche, quantité et coût unitaire
class _ProductSelectionDialog extends StatefulWidget {
  const _ProductSelectionDialog();

  @override
  State<_ProductSelectionDialog> createState() => _ProductSelectionDialogState();
}

class _ProductSelectionDialogState extends State<_ProductSelectionDialog> {
  late ProductController productController;
  late InventoryService inventoryService;
  Product? selectedProduct;
  final _quantityController = TextEditingController(text: '1');
  final _unitCostController = TextEditingController();
  final _searchController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  late ScrollController _scrollController;

  List<Product> filteredProducts = [];
  bool _isSearching = false;
  final RxMap<int, double> _productStocks = RxMap<int, double>(); // Cache reactif pour les stocks

  @override
  void initState() {
    super.initState();
    productController = Get.find<ProductController>();
    inventoryService = InventoryService(Get.find<AuthService>());
    _scrollController = ScrollController();
    _scrollController.addListener(_onScroll);

    // Charger les produits au démarrage
    _loadAllProducts();
    _searchController.addListener(_filterProducts);
  }

  void _loadAllProducts() async {
    // Le ProductController charge maintenant tous les produits à la fois
    // Pas besoin de boucle while pour la pagination
    await productController.loadProducts();
    _filterProducts();

    // Charger les stocks de tous les produits en parallèle
    _loadProductStocks();
  }

  /// Charge les stocks de tous les produits affichés
  void _loadProductStocks() async {
    try {
      // Charger tous les stocks en parallèle pour une meilleure performance
      final futures = productController.products.map((product) async {
        try {
          final response = await inventoryService.getProductStock(product.id);
          if (response.success && response.data != null) {
            _productStocks[product.id] = response.data!.quantiteDisponible;
            print('');
          }
        } catch (e) {
          print('⚠️ Erreur chargement stock ${product.nom}: $e');
          _productStocks[product.id] = 0.0; // Définir à 0 en cas d'erreur
        }
      });

      // Attendre que tous les stocks soient chargés
      await Future.wait(futures);
      print(' Tous les stocks ont été chargés');
    } catch (e) {
      print(' Erreur lors du chargement des stocks: $e');
    }
  }

  /// Raccourci : crée un article dans le formulaire habituel, puis le sélectionne ici, prêt à être ajouté à la commande
  Future<void> _creerNouvelArticle() async {
    final cree = await Get.toNamed(AppRoutes.createProduct);
    if (cree is! Product || !mounted) return;

    _searchController.clear(); // l'article doit apparaître dans la liste, quel que soit le filtre en cours
    await productController.loadProducts();
    if (!mounted) return;
    _filterProducts();
    _productStocks[cree.id] = 0;
    setState(() {
      selectedProduct = filteredProducts.firstWhereOrNull((p) => p.id == cree.id) ?? cree;
      _unitCostController.text = (cree.prixAchat ?? cree.prixUnitaire * 0.8).toStringAsFixed(0);
    });
    SnackbarHelper.success('procurement_new_product_selected'.trParams({'nom': cree.nom}));
  }

  void _onScroll() {
    // Pagination infinie désactivée - tous les produits sont déjà chargés
  }

  @override
  void dispose() {
    _quantityController.dispose();
    _unitCostController.dispose();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _filterProducts() {
    final query = _searchController.text.toLowerCase();
    setState(() {
      if (query.isEmpty) {
        _isSearching = false;
        filteredProducts = productController.products.where((product) => product.estActif && !product.estService).toList();
        print('');
      } else {
        _isSearching = true;
        filteredProducts = productController.products.where((product) {
          return product.estActif &&
              !product.estService &&
              (product.nom.toLowerCase().contains(query) || product.reference.toLowerCase().contains(query) || (product.description?.toLowerCase().contains(query) ?? false));
        }).toList();
        print('');
      }

      if (selectedProduct != null && !filteredProducts.contains(selectedProduct)) {
        selectedProduct = null;
        _unitCostController.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: Container(
        width: 600,
        height: 700,
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // En-tête
              Row(
                children: [
                  const Icon(Icons.add_shopping_cart, color: Colors.blue),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'procurement_add_product_dialog_title'.tr,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),

              const Divider(height: 32),

              // Recherche de produit + raccourci de création d'un nouvel article
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      decoration: InputDecoration(
                        labelText: 'procurement_search_product'.tr,
                        hintText: 'procurement_search_placeholder'.tr,
                        prefixIcon: const Icon(Icons.search),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Tooltip(
                    message: 'procurement_new_product_tooltip'.tr,
                    child: OutlinedButton.icon(
                      onPressed: _creerNouvelArticle,
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
                      icon: const Icon(Icons.add_box_outlined),
                      label: Text('procurement_new_product'.tr),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 16),

              // Liste des produits avec pagination
              Obx(() {
                final isLoading = productController.isLoading.value;
                final hasMoreData = productController.hasMoreData.value;
                final totalLoaded = productController.products.length;

                return Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${'procurement_select_product'.tr} (${filteredProducts.length} ${'procurement_products_count'.tr.replaceAll('@count', filteredProducts.length.toString()).replaceAll('@total', totalLoaded.toString())}):',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.grey[300]!),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: isLoading && filteredProducts.isEmpty
                              ? Center(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      const CircularProgressIndicator(),
                                      const SizedBox(height: 12),
                                      Text('procurement_loading_products'.tr, style: TextStyle(color: Colors.grey[600])),
                                    ],
                                  ),
                                )
                              : filteredProducts.isEmpty
                                  ? Center(
                                      child: Text(
                                        'procurement_no_product_found'.tr,
                                        style: const TextStyle(color: Colors.grey),
                                      ),
                                    )
                                  : Stack(
                                      children: [
                                        ListView.builder(
                                          controller: _scrollController,
                                          itemCount: filteredProducts.length + (hasMoreData && !_isSearching ? 1 : 0),
                                          itemBuilder: (context, index) {
                                            // Afficher le loading indicator à la fin
                                            if (index >= filteredProducts.length) {
                                              return Padding(
                                                padding: const EdgeInsets.all(16.0),
                                                child: Center(
                                                  child: Column(
                                                    children: [
                                                      const CircularProgressIndicator(strokeWidth: 2),
                                                      const SizedBox(height: 8),
                                                      Text(
                                                        'procurement_loading_more'.tr,
                                                        style: TextStyle(color: Colors.grey[600], fontSize: 12),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              );
                                            }

                                            final product = filteredProducts[index];
                                            final isSelected = selectedProduct?.id == product.id;

                                            return ListTile(
                                              selected: isSelected,
                                              selectedTileColor: Colors.blue.withOpacity(0.1),
                                              leading: CircleAvatar(
                                                backgroundColor: isSelected ? Colors.blue : Colors.grey[300],
                                                child: Icon(
                                                  Icons.inventory_2,
                                                  color: isSelected ? Colors.white : Colors.grey[600],
                                                ),
                                              ),
                                              title: Text(
                                                product.nom,
                                                style: TextStyle(
                                                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                                ),
                                              ),
                                              subtitle: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text('${'procurement_ref'.tr}: ${product.reference}'),
                                                  if (product.description != null && product.description!.isNotEmpty)
                                                    Text(
                                                      product.description!,
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        color: Colors.grey[600],
                                                      ),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  // Afficher le stock disponible
                                                  Padding(
                                                    padding: const EdgeInsets.only(top: 4.0),
                                                    child: _buildStockIndicator(product),
                                                  ),
                                                ],
                                              ),
                                              trailing: Text(
                                                CurrencyConstants.formatAmount(product.prixUnitaire),
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  color: Colors.green,
                                                ),
                                              ),
                                              onTap: () {
                                                setState(() {
                                                  selectedProduct = product;
                                                  _unitCostController.text = (product.prixAchat ?? product.prixUnitaire * 0.8).toStringAsFixed(0);
                                                  print(' Produit sélectionné: ${product.nom}');
                                                });
                                              },
                                            );
                                          },
                                        ),
                                      ],
                                    ),
                        ),
                      ),
                    ],
                  ),
                );
              }),

              const SizedBox(height: 16),

              // Formulaire de quantité et coût
              if (selectedProduct != null) ...[
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.blue.withOpacity(0.05),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.blue.withOpacity(0.2)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${'procurement_select_product'.tr}: ${selectedProduct!.nom}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 12),

                      Row(
                        children: [
                          // Quantité
                          Expanded(
                            child: TextFormField(
                              controller: _quantityController,
                              decoration: InputDecoration(
                                labelText: 'procurement_quantity'.tr + ' *',
                                border: const OutlineInputBorder(),
                                suffixText: 'procurement_units'.tr,
                              ),
                              keyboardType: QuantityUtils.keyboardType(),
 inputFormatters: QuantityUtils.inputFormatters(),
                              validator: (value) {
                                if (value == null || value.isEmpty) {
                                  return 'required'.tr;
                                }
                                final quantity = QuantityUtils.parse(value);
                                if (quantity == null || quantity <= 0) {
                                  return 'procurement_quantity_positive'.tr;
                                }
                                return null;
                              },
                            ),
                          ),

                          const SizedBox(width: 16),

                          // Coût unitaire
                          Expanded(
                            child: TextFormField(
                              controller: _unitCostController,
                              decoration: InputDecoration(
                                labelText: 'procurement_unit_cost'.tr + ' *',
                                border: const OutlineInputBorder(),
                                suffixText: CurrencyConstants.defaultCurrency,
                              ),
                              keyboardType: TextInputType.number,
                              validator: (value) {
                                if (value == null || value.isEmpty) {
                                  return 'required'.tr;
                                }
                                final cost = double.tryParse(value);
                                if (cost == null || cost <= 0) {
                                  return 'procurement_unit_cost_positive'.tr;
                                }
                                return null;
                              },
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 12),

                      // Calcul du total
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.green.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.calculate, size: 16, color: Colors.green),
                            const SizedBox(width: 8),
                            Text(
                              '${'procurement_total'.tr}: ${CurrencyConstants.formatAmount(_calculateTotal())}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                color: Colors.green,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 20),

              // Boutons d'action
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text('cancel'.tr),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton(
                    onPressed: selectedProduct != null ? _addProduct : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.blue,
                      foregroundColor: Colors.white,
                    ),
                    child: Text('procurement_add'.tr),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Construit un indicateur visuel du stock disponible
  Widget _buildStockIndicator(Product product) {
    return Obx(() {
      // Utiliser le stock en cache si disponible, sinon afficher un placeholder
      final rawStock = _productStocks[product.id] ?? 0;
      final isLowStock = rawStock > 0 && rawStock <= product.seuilStockMinimum;
      final isOutOfStock = rawStock == 0;

      Color stockColor;
      String stockText;
      IconData stockIcon;

      if (isOutOfStock) {
        stockColor = Colors.red;
        stockIcon = Icons.cancel;
        stockText = 'inventory_alerts_out_of_stock'.tr;
      } else if (isLowStock) {
        stockColor = Colors.orange;
        stockIcon = Icons.warning;
        stockText = '${'inventory_alerts_low_stock'.tr}: ${formatQty(rawStock)} ${'procurement_units'.tr}';
      } else {
        stockColor = Colors.green;
        stockIcon = Icons.check_circle;
        stockText = '${'procurement_current_stock'.tr}: ${formatQty(rawStock)} ${'procurement_units'.tr}';
      }

      return Row(
        children: [
          Icon(
            stockIcon,
            size: 14,
            color: stockColor,
          ),
          const SizedBox(width: 6),
          Text(
            stockText,
            style: TextStyle(
              fontSize: 12,
              color: stockColor,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      );
    });
  }

  double _calculateTotal() {
    final quantity = QuantityUtils.parse(_quantityController.text) ?? 0;
    final unitCost = double.tryParse(_unitCostController.text) ?? 0;
    return quantity * unitCost;
  }

  void _addProduct() {
    if (_formKey.currentState?.validate() ?? false) {
      final quantity = (QuantityUtils.parse(_quantityController.text) ?? 0);
      final unitCost = double.parse(_unitCostController.text);

      Navigator.of(context).pop({
        'product': selectedProduct,
        'quantity': quantity,
        'unitCost': unitCost,
      });
    }
  }
}

/// Dialogue de sélection de fournisseur avec barre de recherche
class _SupplierSearchDialog extends StatefulWidget {
  final List<Supplier> suppliers;
  const _SupplierSearchDialog({required this.suppliers});

  @override
  State<_SupplierSearchDialog> createState() => _SupplierSearchDialogState();
}

class _SupplierSearchDialogState extends State<_SupplierSearchDialog> {
  final TextEditingController _searchController = TextEditingController();
  List<Supplier> _filtered = [];

  @override
  void initState() {
    super.initState();
    _filtered = widget.suppliers;
    _searchController.addListener(_onSearch);
  }

  void _onSearch() {
    final q = _searchController.text.toLowerCase();
    setState(() {
      _filtered = q.isEmpty ? widget.suppliers : widget.suppliers.where((s) => s.nom.toLowerCase().contains(q) || (s.telephone?.toLowerCase().contains(q) ?? false)).toList();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('procurement_select_supplier'.tr),
      content: SizedBox(
        width: 400,
        height: 450,
        child: Column(
          children: [
            TextField(
              controller: _searchController,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'procurement_search_supplier'.tr,
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                        },
                      )
                    : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 12),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _filtered.isEmpty
                  ? Center(
                      child: Text(
                        'procurement_no_supplier_found'.tr,
                        style: TextStyle(color: Colors.grey.shade600),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _filtered.length,
                      itemBuilder: (context, index) {
                        final supplier = _filtered[index];
                        return ListTile(
                          title: Text(supplier.nom),
                          subtitle: Text(supplier.telephone ?? ''),
                          onTap: () => Navigator.of(context).pop(supplier),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('cancel'.tr),
        ),
      ],
    );
  }
}

/// Dialogue pour modifier la quantité et le prix d'un produit déjà ajouté
class _EditProductDialog extends StatefulWidget {
  final DetailCommandeCreation detail;

  const _EditProductDialog({required this.detail});

  @override
  State<_EditProductDialog> createState() => _EditProductDialogState();
}

class _EditProductDialogState extends State<_EditProductDialog> {
  late TextEditingController _quantityController;
  late TextEditingController _unitCostController;
  final _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _quantityController = TextEditingController(text: formatQty(widget.detail.quantite));
    _unitCostController = TextEditingController(text: widget.detail.coutUnitaire.toStringAsFixed(0));
  }

  @override
  void dispose() {
    _quantityController.dispose();
    _unitCostController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.edit, color: Colors.blue),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'procurement_edit_product'.tr,
              style: const TextStyle(fontSize: 18),
            ),
          ),
        ],
      ),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Nom du produit
            Text(
              widget.detail.produit.nom,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            Text(
              '${'procurement_ref'.tr}: ${widget.detail.produit.reference}',
              style: TextStyle(color: Colors.grey[600], fontSize: 12),
            ),
            const SizedBox(height: 20),

            // Quantité
            TextFormField(
              controller: _quantityController,
              keyboardType: QuantityUtils.keyboardType(),
 inputFormatters: QuantityUtils.inputFormatters(),
              decoration: InputDecoration(
                labelText: 'procurement_qty'.tr,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.numbers),
              ),
              validator: (value) {
                if (value == null || value.isEmpty) return 'procurement_qty_required'.tr;
                final qty = QuantityUtils.parse(value);
                if (qty == null || qty <= 0) return 'procurement_qty_invalid'.tr;
                return null;
              },
            ),
            const SizedBox(height: 16),

            // Prix unitaire
            TextFormField(
              controller: _unitCostController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'procurement_price'.tr,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.attach_money),
                suffixText: 'FCFA',
              ),
              validator: (value) {
                if (value == null || value.isEmpty) return 'procurement_price_required'.tr;
                final price = double.tryParse(value.replaceAll(',', '.'));
                if (price == null || price < 0) return 'procurement_price_invalid'.tr;
                return null;
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('cancel'.tr),
        ),
        ElevatedButton(
          onPressed: _confirmer,
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.blue,
            foregroundColor: Colors.white,
          ),
          child: Text('save'.tr),
        ),
      ],
    );
  }

  void _confirmer() {
    if (_formKey.currentState?.validate() ?? false) {
      Navigator.of(context).pop({
        'quantity': (QuantityUtils.parse(_quantityController.text) ?? 0),
        'unitCost': double.parse(_unitCostController.text.replaceAll(',', '.')),
      });
    }
  }
}
