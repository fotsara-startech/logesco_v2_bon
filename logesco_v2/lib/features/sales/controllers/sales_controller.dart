import '../../../core/utils/quantity_utils.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'dart:async';
import 'dart:convert';
import '../../../core/services/auth_service.dart';
import '../../../core/services/api_service.dart';
import '../../../core/utils/snackbar_utils.dart';
import 'package:logesco_v2/core/utils/snackbar_helper.dart';
import '../../subscription/mixins/subscription_verification_mixin.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../printing/models/print_format.dart';

import '../../products/models/product.dart';
import '../../customers/models/customer.dart';
import '../../customers/services/customer_service.dart';
import '../../customers/controllers/customer_controller.dart';
import '../../dashboard/controllers/dashboard_controller.dart';
import '../models/sale.dart';
import '../services/sales_service.dart';
import '../services/sales_excel_service.dart';
import '../../inventory/services/inventory_service.dart';
import '../../inventory/models/stock_model.dart' hide Product;
import '../../products/controllers/product_controller.dart';
import '../../inventory/controllers/inventory_controller.dart';
import '../../company_settings/services/company_settings_service.dart';
import '../../company_settings/models/company_profile.dart';
import '../../printing/services/printing_service.dart';
import '../../printing/controllers/printing_controller.dart';
import '../../printing/models/models.dart';
import '../../cash_registers/controllers/cash_session_controller.dart';
import '../../boutiques/controllers/boutique_controller.dart';
import '../../commercials/models/commercial.dart';
import '../../proforma/models/proforma_invoice.dart';
import '../../proforma/services/proforma_service.dart';

class SalesController extends GetxController with SubscriptionVerificationMixin {
  final SalesService _salesService = SalesService(Get.find<AuthService>());
  final InventoryService _inventoryService = InventoryService(Get.find<AuthService>());
  final CompanySettingsService _companyService = CompanySettingsService(Get.find<AuthService>());
  final PrintingService _printingService = PrintingService(Get.find<AuthService>());
  final SalesExcelService _excelService = SalesExcelService();

  // État des ventes
  final RxList<Sale> _sales = <Sale>[].obs;
  final Rx<Sale?> _currentSale = Rx<Sale?>(null);
  final Rx<Sale?> _lastCreatedSale = Rx<Sale?>(null);
  final RxBool _isLoading = false.obs;
  final RxBool _isCreating = false.obs;
  final RxBool _isExporting = false.obs;
  // Trigger de rafraîchissement — s'incrémente à chaque vente créée
  final RxInt saleCreatedTrigger = 0.obs;

  // Reçu de suivi de compte en attente d'impression
  final Rx<Receipt?> _pendingAccountUsageReceipt = Rx<Receipt?>(null);

  // État des informations d'entreprise
  final Rx<CompanyProfile?> _companyProfile = Rx<CompanyProfile?>(null);

  // Gestion des stocks
  final RxMap<int, Stock> _productStocks = <int, Stock>{}.obs;

  // Gestion des produits pour la vente (copie locale avec tri)
  final RxList<Product> _productsForSale = <Product>[].obs;
  final RxString _productSearchQuery = ''.obs;
  // Index du produit "surligné" dans la liste filtrée, pour la navigation au
  // clavier (flèches haut/bas + Entrée) dans le champ de recherche produit.
  final RxInt _highlightedProductIndex = 0.obs;
  final RxString _productSortBy = 'nom'.obs; // nom, prix, reference, categorie
  final RxBool _productSortAscending = true.obs;

  // Panier de vente
  final RxList<CartItem> _cartItems = <CartItem>[].obs;
  final Rx<Customer?> _selectedCustomer = Rx<Customer?>(null);
  final Rx<Commercial?> _selectedCommercial = Rx<Commercial?>(null);
  final RxString _paymentMode = 'comptant'.obs;
  final RxDouble _discount = 0.0.obs;
  final RxDouble _amountPaid = 0.0.obs;
  // L'excédent payé est ajouté au solde du client (pas de monnaie) au lieu d'être rendu
  final RxBool _resteVersSolde = false.obs;
  final Rx<PrintFormat> _selectedReceiptFormat = PrintFormat.thermal.obs;
  final Rx<PrintMode> _printMode = PrintMode.preview.obs;
  final Rx<DateTime?> _customSaleDate = Rx<DateTime?>(null);
  final GetStorage _printPrefsStorage = GetStorage();
  static const String _printModeStorageKey = 'sales_print_mode';

  // TVA
  final RxBool _tvaEnabled = false.obs;
  bool get tvaEnabled => _tvaEnabled.value;
  void setTvaEnabled(bool value) => _tvaEnabled.value = value;

  // Pagination
  final RxInt _currentPage = 1.obs;
  final RxInt _totalPages = 1.obs;
  final RxBool _hasMoreData = true.obs;

  // Filtres
  final RxString _statusFilter = ''.obs;
  final RxString _paymentModeFilter = ''.obs;
  final Rx<DateTime?> _startDateFilter = Rx<DateTime?>(null);
  final Rx<DateTime?> _endDateFilter = Rx<DateTime?>(null);
  final RxInt _vendeurIdFilter = 0.obs;
  final RxInt _commercialIdFilter = 0.obs;

  // Liste des vendeurs pour le filtre
  final RxList<Map<String, dynamic>> _vendeurs = <Map<String, dynamic>>[].obs;
  List<Map<String, dynamic>> get vendeurs => _vendeurs;

  // Liste des commerciaux actifs — n'existe que pour les clients qui
  // utilisent cette fonctionnalité optionnelle (voir feature commercials).
  // Un sélecteur qui en dépend doit toujours vérifier `commerciaux.isNotEmpty`
  // avant de s'afficher, pour rester invisible chez les autres clients.
  final RxList<Commercial> _commerciaux = <Commercial>[].obs;
  List<Commercial> get commerciaux => _commerciaux;

  // Recherche
  final RxString _searchQuery = ''.obs;
  final RxList<Sale> _filteredSales = <Sale>[].obs;

  // Mode d'affichage (liste ou tableau)
  final RxString _viewMode = 'list'.obs; // 'list', 'table' ou 'details'
  String get viewMode => _viewMode.value;
  void setViewMode(String mode) => _viewMode.value = mode;

  // Visibilité des filtres
  final RxBool _filtersVisible = true.obs;
  bool get filtersVisible => _filtersVisible.value;
  void toggleFiltersVisibility() => _filtersVisible.value = !_filtersVisible.value;

  // Getters
  List<Sale> get sales => _searchQuery.value.isEmpty ? _sales : _filteredSales;
  Sale? get currentSale => _currentSale.value;
  Sale? get lastCreatedSale => _lastCreatedSale.value;
  bool get isLoading => _isLoading.value;
  bool get isCreating => _isCreating.value;
  bool get isExporting => _isExporting.value;
  CompanyProfile? get companyProfile => _companyProfile.value;
  Receipt? get pendingAccountUsageReceipt => _pendingAccountUsageReceipt.value;

  List<CartItem> get cartItems => _cartItems;
  Customer? get selectedCustomer => _selectedCustomer.value;
  Commercial? get selectedCommercial => _selectedCommercial.value;
  String get paymentMode => _paymentMode.value;
  double get discount => _discount.value;
  double get amountPaid => _amountPaid.value;
  PrintFormat get selectedReceiptFormat => _selectedReceiptFormat.value;
  PrintMode get printMode => _printMode.value;
  DateTime? get customSaleDate => _customSaleDate.value;

  int get currentPage => _currentPage.value;
  int get totalPages => _totalPages.value;
  bool get hasMoreData => _hasMoreData.value;

  // Getters pour les filtres
  String get statusFilter => _statusFilter.value;
  String get paymentModeFilter => _paymentModeFilter.value;
  int get vendeurIdFilter => _vendeurIdFilter.value;
  int get commercialIdFilter => _commercialIdFilter.value;

  // Getters pour les produits de vente
  List<Product> get productsForSale => _productsForSale;
  String get productSearchQuery => _productSearchQuery.value;
  String get productSortBy => _productSortBy.value;
  bool get productSortAscending => _productSortAscending.value;

  // Calculs du panier
  double get cartSubtotal => _cartItems.fold(0.0, (sum, item) => sum + item.totalPrice);
  double get cartOriginalSubtotal => _cartItems.fold(0.0, (sum, item) => sum + (item.originalPrice * item.quantity));
  double get cartTotal => cartSubtotal - discount;
  double get remainingAmount => cartTotal - amountPaid;

  // Calculs TVA
  double get tvaRate => (_tvaEnabled.value ? (_companyProfile.value?.tvaRate ?? 0.0) : 0.0);
  double get tvaAmount => cartSubtotal * tvaRate / 100;
  double get cartTotalTTC => cartSubtotal + tvaAmount;

  @override
  void onInit() {
    super.onInit();
    _loadPrintMode();
    loadSales();
    _initializeStocks();
    _loadCompanyProfile();
    loadProductsForSale();
    _loadVendeurs();
    _loadCommerciaux();

    // Vérifier l'abonnement au démarrage
    _initializeSubscriptionChecks();
  }

  /// Initialise les vérifications d'abonnement
  Future<void> _initializeSubscriptionChecks() async {
    // Attendre un peu pour que les services soient initialisés
    await Future.delayed(const Duration(milliseconds: 500));

    // Vérifier et afficher les avertissements d'abonnement
    await checkAndShowSubscriptionWarnings();
  }

  // Chargement de la liste des vendeurs pour le filtre
  Future<void> _loadVendeurs() async {
    try {
      final token = await Get.find<AuthService>().getToken();
      if (token == null) return;
      final response = await http.get(
        Uri.parse('${Get.find<ApiService>().baseUrl}/users'),
        headers: {'Authorization': 'Bearer $token'},
      );
      if (response.statusCode == 200) {
        final jsonData = json.decode(response.body);
        final data = jsonData['data'] as List<dynamic>? ?? [];
        _vendeurs.assignAll(data
            .map((u) => {
                  'id': u['id'],
                  'nomUtilisateur': u['nomUtilisateur'] ?? '',
                })
            .toList());
      }
    } catch (e) {
      print('⚠️ Impossible de charger les vendeurs: $e');
    }
  }

  // Chargement des commerciaux terrain actifs (fonctionnalité optionnelle —
  // liste vide chez les clients qui ne l'utilisent pas, c'est ce qui rend
  // le sélecteur invisible dans l'écran de vente, cf. `commerciaux.isNotEmpty`)
  Future<void> _loadCommerciaux() async {
    try {
      final token = await Get.find<AuthService>().getToken();
      if (token == null) return;
      final response = await http.get(
        Uri.parse('${Get.find<ApiService>().baseUrl}/commerciaux?isActive=true'),
        headers: {'Authorization': 'Bearer $token'},
      );
      if (response.statusCode == 200) {
        final jsonData = json.decode(response.body);
        final data = jsonData['data'] as List<dynamic>? ?? [];
        _commerciaux.assignAll(data.map((c) => Commercial.fromJson(c as Map<String, dynamic>)).toList());
      }
    } catch (e) {
      print('⚠️ Impossible de charger les commerciaux: $e');
    }
  }

  // Chargement du profil d'entreprise
  Future<void> _loadCompanyProfile() async {
    try {
      print('📊 Chargement du profil d\'entreprise depuis l\'API...');
      final response = await _companyService.getCompanyProfile(forceRefresh: true);
      if (response.success && response.data != null) {
        _companyProfile.value = response.data;
        print('✅ Profil d\'entreprise chargé pour les ventes');
        print('📋 === DONNÉES D\'ENTREPRISE RÉCUPÉRÉES ===');
        print('📋 Nom: ${response.data!.name}');
        print('📋 Adresse: ${response.data!.address}');
        print('📋 Localisation: ${response.data!.location ?? 'Non définie'}');
        print('📋 Téléphone: ${response.data!.phone ?? 'Non défini'}');
        print('📋 Email: ${response.data!.email ?? 'Non défini'}');
        print('📋 NUI/RCCM: ${response.data!.nuiRccm ?? 'Non défini'}');
        print('📋 ========================================');
      } else {
        print('⚠️ Aucun profil d\'entreprise configuré');
        print('💡 Allez dans Paramètres > Entreprise pour configurer les informations');
      }
    } catch (e) {
      print('❌ Erreur lors du chargement du profil d\'entreprise: $e');
    }
  }

  // Méthode publique pour recharger le profil d'entreprise
  Future<void> refreshCompanyProfile() async {
    await _loadCompanyProfile();
  }

  /// Génère manuellement un reçu pour une vente existante
  Future<bool> generateReceiptForSaleId(int saleId, {PrintFormat? format}) async {
    try {
      // Charger la vente si nécessaire
      final sale = _sales.firstWhere((s) => s.id == saleId, orElse: () => throw Exception('Vente non trouvée'));

      await _generateReceiptForSale(sale);
      return true;
    } catch (e) {
      print('❌ Erreur lors de la génération manuelle du reçu: $e');
      SnackbarUtils.showError('sales_receipt_generation_error'.trParams({'error': '$e'}));
      return false;
    }
  }

  // Initialisation des stocks avec fallback vers les données de test
  Future<void> _initializeStocks() async {
    await loadStocks();

    // Ne pas utiliser automatiquement les données de test
    // L'utilisateur peut les charger manuellement avec le bouton de débogage
    if (_productStocks.isEmpty) {
      print('⚠️ Aucun stock chargé depuis l\'API');
      print('💡 Utilisez le bouton de débogage pour charger des données de test si nécessaire');
    }
  }

  // Méthode pour recharger les stocks manuellement
  Future<void> refreshStocks() async {
    print('🔄 Rafraîchissement manuel des stocks...');
    await loadStocks();

    // Afficher un résumé des stocks chargés
    if (_productStocks.isNotEmpty) {
      final stocksWithQuantity = _productStocks.values.where((s) => s.quantiteDisponible > 0).length;
      final stocksEmpty = _productStocks.values.where((s) => s.quantiteDisponible == 0).length;

      print('📊 Résumé des stocks:');
      print('   - Total produits: ${_productStocks.length}');
      print('   - Avec stock: $stocksWithQuantity');
      print('   - Stock vide: $stocksEmpty');

      // Afficher quelques exemples
      print('📦 Exemples de stocks:');
      _productStocks.entries.take(5).forEach((entry) {
        print('   - Produit ${entry.key}: ${formatQty(entry.value.quantiteDisponible)} unités');
      });
    }
  }

  // Méthode de débogage pour afficher les stocks
  void debugPrintStocks() {
    print('=== DEBUG STOCKS ===');
    print('Total stocks en mémoire: ${_productStocks.length}');

    if (_productStocks.isEmpty) {
      print('⚠️ AUCUN STOCK EN MÉMOIRE!');
      print('💡 Cliquez sur le bouton de rafraîchissement pour charger les stocks');
      return;
    }

    print('\n📦 Liste des stocks:');
    _productStocks.forEach((produitId, stock) {
      print('Produit $produitId: ${formatQty(stock.quantiteDisponible)} disponible, ${formatQty(stock.quantiteReservee)} réservé');
    });

    print('\n📊 Statistiques:');
    final totalDisponible = _productStocks.values.fold(0.0, (sum, stock) => sum + stock.quantiteDisponible);
    final totalReserve = _productStocks.values.fold(0.0, (sum, stock) => sum + stock.quantiteReservee);
    print('Total disponible: $totalDisponible');
    print('Total réservé: $totalReserve');
  }

  // Méthode pour forcer l'utilisation des données de test
  void loadTestStocks() {
    print('🧪 Chargement forcé des données de test...');
    _productStocks.clear();

    // Simuler des données de test directement
    final testStocks = [
      Stock(id: 1, produitId: 1, quantiteDisponible: 50, quantiteReservee: 5, derniereMaj: DateTime.now()),
      Stock(id: 2, produitId: 2, quantiteDisponible: 25, quantiteReservee: 0, derniereMaj: DateTime.now()),
      Stock(id: 3, produitId: 3, quantiteDisponible: 3, quantiteReservee: 0, derniereMaj: DateTime.now()), // Correspond au vrai stock
      Stock(id: 4, produitId: 4, quantiteDisponible: 0, quantiteReservee: 0, derniereMaj: DateTime.now()),
      Stock(id: 5, produitId: 5, quantiteDisponible: 75, quantiteReservee: 2, derniereMaj: DateTime.now()),
      Stock(id: 6, produitId: 6, quantiteDisponible: 200, quantiteReservee: 15, derniereMaj: DateTime.now()),
      Stock(id: 7, produitId: 7, quantiteDisponible: 3, quantiteReservee: 1, derniereMaj: DateTime.now()),
      Stock(id: 8, produitId: 8, quantiteDisponible: 150, quantiteReservee: 20, derniereMaj: DateTime.now()),
      Stock(id: 9, produitId: 9, quantiteDisponible: 30, quantiteReservee: 5, derniereMaj: DateTime.now()),
      Stock(id: 10, produitId: 10, quantiteDisponible: 85, quantiteReservee: 8, derniereMaj: DateTime.now()),
    ];

    for (final stock in testStocks) {
      _productStocks[stock.produitId] = stock;
    }

    print('✅ ${_productStocks.length} stocks de test chargés');
    // SnackbarUtils.showSuccess('⚠️ ${_productStocks.length} stocks de TEST chargés (pas les vraies données)');
  }

  // Méthode pour vérifier le stock réel d'un produit avant la vente
  Future<bool> verifyRealStock(int productId, double requestedQuantity) async {
    try {
      final response = await _inventoryService.getProductStock(productId);
      if (response.success && response.data != null) {
        final realStock = response.data!;

        if (realStock.quantiteDisponible + 1e-9 < requestedQuantity) {
          SnackbarUtils.showError('sales_stock_check_mismatch'.trParams({
            'displayed': formatQty(getRawStockQuantity(productId)),
            'real': formatQty(realStock.quantiteDisponible),
            'requested': formatQty(requestedQuantity),
          }));
          return false;
        }
        return true;
      }
      return true; // Si on ne peut pas vérifier, on laisse passer
    } catch (e) {
      print('Erreur lors de la vérification du stock: $e');
      return true; // Si on ne peut pas vérifier, on laisse passer
    }
  }

  // Gestion des ventes
  /// Si l'utilisateur n'est pas admin, force le filtre sur ses propres ventes
  /// — sauf si l'admin a activé "les vendeurs voient toutes les ventes" dans
  /// les paramètres d'entreprise. Le serveur applique la même règle de son
  /// côté (sales.js), donc ce filtre client n'est qu'un confort d'affichage,
  /// pas la barrière de sécurité (voir backend).
  int? _resolveEffectiveVendeurId() {
    try {
      final authController = Get.find<AuthController>();
      final currentUser = authController.currentUser.value;
      final vendeursVoientTout = _companyProfile.value?.vendeursSeeAllSales ?? false;
      if (currentUser != null && !currentUser.role.isAdmin && !vendeursVoientTout) {
        // Vendeur : ne voit que ses propres ventes
        return currentUser.id;
      }
      // Admin, ou réglage "voir toutes les ventes" activé : filtre manuel (ou aucun filtre)
      return _vendeurIdFilter.value > 0 ? _vendeurIdFilter.value : null;
    } catch (e) {
      return _vendeurIdFilter.value > 0 ? _vendeurIdFilter.value : null;
    }
  }

  Future<void> loadSales({bool refresh = false}) async {
    if (refresh) {
      _currentPage.value = 1;
      _hasMoreData.value = true;
      _sales.clear();
    }

    if (!_hasMoreData.value) return;

    _isLoading.value = true;

    final effectiveVendeurId = _resolveEffectiveVendeurId();
    final activeBoutiqueId = BoutiqueController.getActiveBoutiqueId();

    print('🔍 [DIAGNOSTIC VENTES]');
    print('   - Page: ${_currentPage.value}');
    print('   - Boutique active: $activeBoutiqueId');
    print('   - Vendeur filter: $effectiveVendeurId');
    print('   - Statut filter: ${_statusFilter.value.isEmpty ? "AUCUN" : _statusFilter.value}');
    print('   - Mode paiement filter: ${_paymentModeFilter.value.isEmpty ? "AUCUN" : _paymentModeFilter.value}');
    print('   - Date début: ${_startDateFilter.value}');
    print('   - Date fin: ${_endDateFilter.value}');

    try {
      final response = await _salesService.getSales(
        page: _currentPage.value,
        statut: _statusFilter.value.isEmpty ? null : _statusFilter.value,
        modePaiement: _paymentModeFilter.value.isEmpty ? null : _paymentModeFilter.value,
        dateDebut: _startDateFilter.value,
        dateFin: _endDateFilter.value,
        vendeurId: effectiveVendeurId,
        commercialId: _commercialIdFilter.value > 0 ? _commercialIdFilter.value : null,
        boutiqueId: activeBoutiqueId,
      );

      if (response.success && response.data != null) {
        print('✅ [DIAGNOSTIC] Réponse API réussie');
        print('   - Nombre de ventes reçues: ${response.data!.length}');
        print('   - Pagination: ${response.pagination?.toString() ?? "null"}');

        if (response.data!.isNotEmpty) {
          print('   - Première vente: ${response.data!.first.numeroVente} (Boutique: ${response.data!.first.clientId})');
        }

        if (refresh) {
          _sales.assignAll(response.data!);
        } else {
          _sales.addAll(response.data!);
        }

        if (response.pagination != null) {
          _currentPage.value = response.pagination!.page;
          _totalPages.value = response.pagination!.totalPages;
          _hasMoreData.value = _currentPage.value < _totalPages.value;
        }

        print('   - Total ventes en mémoire après chargement: ${_sales.length}');
      } else {
        print('❌ [DIAGNOSTIC] Erreur API: ${response.message}');
        SnackbarUtils.showError(response.message ?? 'sales_load_error'.tr);
      }
    } catch (e) {
      print('❌ [DIAGNOSTIC] Exception lors du chargement: $e');
      SnackbarUtils.showError('sales_load_error_detail'.trParams({'error': '$e'}));
    } finally {
      _isLoading.value = false;
    }
  }

  Future<void> loadMoreSales() async {
    if (_hasMoreData.value && !_isLoading.value) {
      _currentPage.value++;
      await loadSales();
    }
  }

  /// Exporte vers Excel toutes les ventes correspondant aux filtres
  /// actuellement actifs (pas seulement la page déjà chargée en mémoire).
  Future<void> exportToExcel() async {
    if (_isExporting.value) return;
    _isExporting.value = true;

    try {
      SnackbarHelper.info('sales_export_fetching'.tr, title: 'customers_export_in_progress'.tr);

      final effectiveVendeurId = _resolveEffectiveVendeurId();
      final activeBoutiqueId = BoutiqueController.getActiveBoutiqueId();

      final List<Sale> allSales = [];
      int page = 1;
      const limit = 100; // plafond serveur (venteSchemas.search), voir backend/src/validation/schemas.js
      bool hasMore = true;

      while (hasMore) {
        final response = await _salesService.getSales(
          page: page,
          limit: limit,
          statut: _statusFilter.value.isEmpty ? null : _statusFilter.value,
          modePaiement: _paymentModeFilter.value.isEmpty ? null : _paymentModeFilter.value,
          dateDebut: _startDateFilter.value,
          dateFin: _endDateFilter.value,
          vendeurId: effectiveVendeurId,
          commercialId: _commercialIdFilter.value > 0 ? _commercialIdFilter.value : null,
          boutiqueId: activeBoutiqueId,
        );

        if (!response.success || response.data == null) {
          SnackbarUtils.showError(response.message ?? 'sales_fetch_error'.tr);
          return;
        }

        allSales.addAll(response.data!);

        final pagination = response.pagination;
        hasMore = pagination != null && page < pagination.totalPages && response.data!.isNotEmpty;
        page++;
      }

      if (allSales.isEmpty) {
        SnackbarHelper.info('sales_export_no_data'.tr);
        return;
      }

      SnackbarHelper.info('customers_export_generating'.tr, title: 'customers_export_in_progress'.tr);
      final filePath = await _excelService.exportSalesToExcel(allSales);

      if (filePath != null) {
        SnackbarHelper.success('sales_export_count_success'.trParams({'count': '${allSales.length}'}), title: 'customers_export_success'.tr, duration: const Duration(seconds: 4));
      } else {
        SnackbarHelper.error('sales_export_excel_generation_error'.tr);
      }
    } catch (e) {
      print('❌ Erreur export ventes Excel: $e');
      SnackbarHelper.error('sales_export_excel_error_detail'.trParams({'error': '$e'}));
    } finally {
      _isExporting.value = false;
    }
  }

  Future<void> loadSale(int id) async {
    _isLoading.value = true;

    try {
      final response = await _salesService.getSale(id);
      if (response.success && response.data != null) {
        _currentSale.value = response.data;
      } else {
        SnackbarUtils.showError(response.message ?? 'sales_load_sale_error'.tr);
      }
    } catch (e) {
      SnackbarUtils.showError('sales_load_sale_error'.tr);
    } finally {
      _isLoading.value = false;
    }
  }

  /// Recherche les ventes par nom du client ou numéro de vente
  void searchSales(String query) {
    _searchQuery.value = query;

    if (query.isEmpty) {
      _filteredSales.clear();
      return;
    }

    final queryLower = query.toLowerCase();
    _filteredSales.assignAll(
      _sales.where((sale) {
        // Recherche par numéro de vente
        if (sale.numeroVente.toLowerCase().contains(queryLower)) {
          return true;
        }

        // Recherche par nom du client
        if (sale.client != null) {
          final fullName = '${sale.client!.nom} ${sale.client!.prenom ?? ''}'.toLowerCase().trim();
          if (fullName.contains(queryLower)) {
            return true;
          }

          // Recherche aussi par nom seul et prénom seul
          if (sale.client!.nom.toLowerCase().contains(queryLower) || (sale.client!.prenom != null && sale.client!.prenom!.toLowerCase().contains(queryLower))) {
            return true;
          }
        }

        return false;
      }).toList(),
    );
  }

  // Gestion des stocks
  Future<void> loadStocks() async {
    try {
      print('📦 Chargement des stocks...');
      _productStocks.clear();

      int page = 1;
      bool hasMore = true;

      // Charger toutes les pages de stocks
      while (hasMore) {
        final response = await _inventoryService.getStock(page: page, limit: 100);

        if (response.success && response.data != null) {
          for (final stock in response.data!) {
            _productStocks[stock.produitId] = stock;
            print('Stock chargé - Produit ${stock.produitId}: ${formatQty(stock.quantiteDisponible)}');
          }

          // Vérifier s'il y a plus de données
          if (response.pagination != null) {
            hasMore = response.pagination!.hasNext;
            page++;
            print('📦 Page $page chargée, ${response.data!.length} stocks');
          } else {
            hasMore = false;
          }
        } else {
          print('❌ Erreur lors du chargement des stocks page $page: ${response.message}');
          hasMore = false;
        }
      }

      print('✅ Total stocks chargés: ${_productStocks.length}');
      if (_productStocks.isNotEmpty) {
        // SnackbarUtils.showSuccess('${_productStocks.length} stocks chargés');
      } else {
        print('⚠️ Aucun stock chargé depuis l\'API');
      }
    } catch (e) {
      print('❌ Erreur lors du chargement des stocks: $e');
      SnackbarUtils.showError('sales_load_stocks_connection_error'.tr);
    }
  }

  // Gestion des produits pour la vente
  Future<void> loadProductsForSale() async {
    try {
      print('📦 Chargement des produits pour la vente...');
      final productController = Get.find<ProductController>();

      // Charger les produits si nécessaire
      if (productController.products.isEmpty) {
        await productController.loadProducts();
      }

      // Copier les produits dans la liste locale
      _productsForSale.assignAll(productController.products);

      // Appliquer le tri
      _applySortingToProducts();

      print('✅ ${_productsForSale.length} produits chargés pour la vente');
    } catch (e) {
      print('❌ Erreur lors du chargement des produits: $e');
      SnackbarUtils.showError('sales_load_products_error'.tr);
    }
  }

  /// Met à jour la recherche de produits
  void updateProductSearchQuery(String query) {
    _productSearchQuery.value = query;
    _filterAndSortProducts();
    _highlightedProductIndex.value = 0;
  }

  // Navigation au clavier dans la liste de résultats produits
  int get highlightedProductIndex => _highlightedProductIndex.value;

  void moveProductHighlight(int delta) {
    if (_productsForSale.isEmpty) return;
    final next = _highlightedProductIndex.value + delta;
    _highlightedProductIndex.value = next.clamp(0, _productsForSale.length - 1);
  }

  /// Produit actuellement surligné (ou null si la liste est vide)
  Product? get highlightedProduct {
    if (_productsForSale.isEmpty) return null;
    final index = _highlightedProductIndex.value.clamp(0, _productsForSale.length - 1);
    return _productsForSale[index];
  }

  /// Change l'ordre de tri des produits
  void toggleProductSort() {
    _productSortAscending.value = !_productSortAscending.value;
    _applySortingToProducts();
  }

  /// Définit le critère de tri des produits
  void setProductSortBy(String sortField) {
    if (_productSortBy.value == sortField) {
      // Si on clique sur le même critère, on bascule l'ordre
      _productSortAscending.value = !_productSortAscending.value;
    } else {
      // Nouveau critère, trier en ordre croissant par défaut
      _productSortBy.value = sortField;
      _productSortAscending.value = true;
    }
    _applySortingToProducts();
  }

  /// Applique le tri à la liste des produits
  void _applySortingToProducts() {
    final productController = Get.find<ProductController>();
    List<Product> sortedProducts = List.from(productController.products);

    // Appliquer la recherche d'abord
    if (_productSearchQuery.value.isNotEmpty) {
      final query = _productSearchQuery.value.toLowerCase();
      sortedProducts = sortedProducts.where((product) {
        return product.nom.toLowerCase().contains(query) ||
            product.reference.toLowerCase().contains(query) ||
            (product.codeBarre?.toLowerCase().contains(query) ?? false) ||
            (product.categorie?.toLowerCase().contains(query) ?? false);
      }).toList();
    }

    // Appliquer le tri
    switch (_productSortBy.value) {
      case 'nom':
        sortedProducts.sort((a, b) => _productSortAscending.value ? a.nom.toLowerCase().compareTo(b.nom.toLowerCase()) : b.nom.toLowerCase().compareTo(a.nom.toLowerCase()));
        break;
      case 'prix':
        sortedProducts.sort((a, b) => _productSortAscending.value ? a.prixUnitaire.compareTo(b.prixUnitaire) : b.prixUnitaire.compareTo(a.prixUnitaire));
        break;
      case 'reference':
        sortedProducts.sort((a, b) => _productSortAscending.value ? a.reference.compareTo(b.reference) : b.reference.compareTo(a.reference));
        break;
      case 'categorie':
        sortedProducts.sort((a, b) {
          final catA = a.categorie ?? '';
          final catB = b.categorie ?? '';
          return _productSortAscending.value ? catA.toLowerCase().compareTo(catB.toLowerCase()) : catB.toLowerCase().compareTo(catA.toLowerCase());
        });
        break;
    }

    _productsForSale.assignAll(sortedProducts);
  }

  /// Filtre et trie les produits
  void _filterAndSortProducts() {
    _applySortingToProducts();
  }

  /// Rafraîchit les produits et les stocks
  Future<void> refreshProductsAndStocks() async {
    await Future.wait([
      loadProductsForSale(),
      loadStocks(),
    ]);
  }

  Stock? getProductStock(int productId) {
    return _productStocks[productId];
  }

  double getAvailableQuantity(int productId) {
    final stock = getProductStock(productId);
    final stockQuantity = stock?.quantiteDisponible ?? 0;

    // Soustraire la quantité déjà dans le panier
    final cartQuantity = _cartItems.where((item) => item.productId == productId).fold(0.0, (sum, item) => sum + item.quantity);

    final availableQuantity = QuantityUtils.round(stockQuantity - cartQuantity);

    return availableQuantity > 0 ? availableQuantity : 0;
  }

  // Méthode pour obtenir la quantité en stock brute (sans tenir compte du panier)
  double getRawStockQuantity(int productId) {
    final stock = getProductStock(productId);
    return stock?.quantiteDisponible ?? 0;
  }

  bool isQuantityAvailable(int productId, double requestedQuantity) {
    // Pour les services, toujours disponible
    final stock = getProductStock(productId);
    if (stock == null) return true; // Probablement un service

    return stock.quantiteDisponible + 1e-9 >= requestedQuantity;
  }

  // Gestion du panier
  Future<void> addToCart(Product product, {double quantity = 1}) async {
    // Vérifier le stock pour les produits physiques
    if (!product.estService) {
      final existingQuantity = _cartItems.where((item) => item.productId == product.id).fold(0.0, (sum, item) => sum + item.quantity);

      final totalRequestedQuantity = QuantityUtils.round(existingQuantity + quantity);

      // Vérifier d'abord avec les données locales
      if (!isQuantityAvailable(product.id, totalRequestedQuantity)) {
        final availableQuantity = getAvailableQuantity(product.id);
        SnackbarUtils.showError('sales_stock_insufficient_local'.trParams({'available': formatQty(availableQuantity), 'requested': formatQty(totalRequestedQuantity)}));
        return;
      }

      // Vérifier avec le stock réel de l'API si possible
      final realStockOk = await verifyRealStock(product.id, totalRequestedQuantity);
      if (!realStockOk) {
        return; // Le message d'erreur est déjà affiché dans verifyRealStock
      }
    }

    final existingIndex = _cartItems.indexWhere((item) => item.productId == product.id);

    if (existingIndex >= 0) {
      _cartItems[existingIndex].quantity = QuantityUtils.round(_cartItems[existingIndex].quantity + quantity);
      _cartItems.refresh();
    } else {
      _cartItems.add(CartItem(
        productId: product.id,
        productName: product.nom,
        productReference: product.reference,
        quantity: quantity,
        unitPrice: product.prixUnitaire,
        originalPrice: product.prixUnitaire,
        maxDiscountAllowed: product.remiseMaxAutorisee,
        discountApplied: 0.0,
      ));
    }
  }

  void updateCartItemQuantity(int productId, double quantity) {
    final index = _cartItems.indexWhere((item) => item.productId == productId);
    if (index >= 0) {
      if (quantity <= 0) {
        _cartItems.removeAt(index);
      } else {
        // Vérifier le stock pour les produits physiques
        final stock = getProductStock(productId);
        if (stock != null && !isQuantityAvailable(productId, quantity)) {
          final availableQuantity = getAvailableQuantity(productId);
          SnackbarUtils.showError('sales_stock_insufficient_detail'.trParams({'available': formatQty(availableQuantity), 'requested': formatQty(quantity)}));
          return;
        }

        _cartItems[index].quantity = QuantityUtils.round(quantity);
        _cartItems.refresh();
      }
    }
  }

  void updateCartItemPrice(int productId, double price) {
    final index = _cartItems.indexWhere((item) => item.productId == productId);

    if (index >= 0) {
      final item = _cartItems[index];

      // 🔍 CORRECTION: Préserver le prix original lors de la modification du prix
      if (item.originalPrice == item.unitPrice) {
        // Le prix original n'a pas encore été modifié, le sauvegarder
        print('💰 REMISE APPLIQUÉE: ${item.productName} (${item.originalPrice} → $price FCFA)');
        _cartItems[index] = item.copyWith(unitPrice: price);
      } else {
        // Le prix original est déjà sauvegardé, juste changer le prix actuel
        _cartItems[index] = item.copyWith(unitPrice: price);
      }

      _cartItems.refresh();
    }
  }

  /// Ramène au minimum autorisé (prix original - remise max) tout prix
  /// unitaire du panier qui serait en-dessous. Le champ de saisie affiche
  /// déjà une erreur dès qu'un prix invalide est tapé (voir cart_widget.dart)
  /// mais n'empêche pas la saisie ni la validation — cette méthode est
  /// appelée juste avant la validation (vente ou proforma) pour garantir
  /// qu'aucun prix invalide n'est jamais réellement enregistré.
  void clampCartPricesToMinimum() {
    for (int i = 0; i < _cartItems.length; i++) {
      final item = _cartItems[i];
      final minPrice = item.originalPrice - item.maxDiscountAllowed;
      if (item.unitPrice < minPrice) {
        _cartItems[i] = item.copyWith(unitPrice: minPrice);
      }
    }
  }

  void removeFromCart(int productId) {
    _cartItems.removeWhere((item) => item.productId == productId);
    _productsWithLineError.remove(productId);
  }

  /// Charge directement une liste d'items dans le panier (pour édition proforma)
  void loadCartItems(List<CartItem> items) {
    _cartItems.assignAll(items);
  }

  void clearCart() {
    _cartItems.clear();
    _selectedCustomer.value = null;
    _selectedCommercial.value = null;
    _paymentMode.value = 'comptant';
    _discount.value = 0.0;
    _amountPaid.value = 0.0;
    _resteVersSolde.value = false;
    _customSaleDate.value = null;
    _tvaEnabled.value = false;
    _productsWithLineError.clear();
    _pendingAccountUsageReceipt.value = null; // Effacer le reçu de suivi en attente
  }

  // Validation des lignes du panier (prix/quantité) — alimenté par les
  // champs d'édition du panier (cart_widget.dart, le panier mobile de
  // create_sale_page.dart, et quick_billing_view.dart), qui signalent ici
  // dès qu'une ligne affiche une erreur locale (prix sous le minimum
  // autorisé, quantité dépassant le stock disponible). Tant qu'au moins une
  // ligne est en erreur, le bouton de validation de la facture doit rester
  // désactivé — voir hasCartValidationError.
  final RxSet<int> _productsWithLineError = <int>{}.obs;

  bool get hasCartValidationError => _productsWithLineError.isNotEmpty;

  void setCartLineError(int productId, bool hasError) {
    if (hasError) {
      _productsWithLineError.add(productId);
    } else {
      _productsWithLineError.remove(productId);
    }
  }

  /// Recharge les données pour la boutique active (appelé lors du switch de boutique)
  void reloadForBoutique() {
    clearCart();
    try {
      loadSales(refresh: true);
      loadStocks(); // Recharger le stock de la nouvelle boutique
    } catch (_) {}
  }

  // Configuration de la vente
  void setSelectedCustomer(Customer? customer) {
    // Le client sélectionné vient souvent d'une liste en mémoire
    // (CustomerController.customers) qui n'est ni paginée entièrement, ni
    // rafraîchie après chaque vente : son solde peut être obsolète. On
    // l'affiche immédiatement pour la réactivité, puis on le remplace par
    // la version fraîche du compte dès qu'elle arrive, pour ne jamais
    // afficher une dette périmée au moment de facturer.
    _selectedCustomer.value = customer;
    if (customer != null) {
      _refreshSelectedCustomerDebt(customer.id);
    }
  }

  Future<void> _refreshSelectedCustomerDebt(int customerId) async {
    try {
      final fresh = await Get.find<CustomerService>().getCustomerById(customerId);
      if (fresh == null) return;
      _syncCustomerInList(fresh);
      if (_selectedCustomer.value?.id == customerId) {
        _selectedCustomer.value = fresh;
      }
    } catch (e) {
      // Le solde en cache reste affiché si le rafraîchissement échoue.
      print('⚠️ Rafraîchissement du solde client $customerId impossible: $e');
    }
  }

  Future<void> _refreshSelectedCustomerDebtById(int customerId) => _refreshSelectedCustomerDebt(customerId);

  /// Recharge le solde du client sélectionné depuis le serveur. À attendre
  /// juste avant d'afficher le paiement pour ne jamais présenter une dette
  /// périmée (au plus 4 s : on garde la valeur en cache si le serveur tarde).
  Future<void> refreshSelectedCustomer() async {
    final id = _selectedCustomer.value?.id;
    if (id == null) return;
    await _refreshSelectedCustomerDebt(id).timeout(const Duration(seconds: 4), onTimeout: () {});
  }

  /// Met à jour le solde d'un client dans la liste en mémoire du module client
  /// (utilisée par la recherche de la page de vente) : sans cela, un client
  /// resélectionné après une vente à crédit réapparaît avec son ancien solde
  /// tant qu'on n'a pas rouvert le module client.
  void _syncCustomerInList(Customer fresh) {
    if (!Get.isRegistered<CustomerController>()) return;
    final list = Get.find<CustomerController>().customers;
    final index = list.indexWhere((c) => c.id == fresh.id);
    if (index >= 0) list[index] = fresh;
  }

  void setSelectedCommercial(Commercial? commercial) {
    _selectedCommercial.value = commercial;
  }

  void setPaymentMode(String mode) {
    _paymentMode.value = mode;
    // Ne plus écraser automatiquement le montant payé
    // Le montant payé doit être défini explicitement via setAmountPaid
  }

  void setDiscount(double discount) {
    _discount.value = discount;
    // Ne plus écraser automatiquement le montant payé
    // Le montant payé doit être défini explicitement via setAmountPaid
  }

  void setAmountPaid(double amount) {
    _amountPaid.value = amount;
  }

  void setResteVersSolde(bool value) {
    _resteVersSolde.value = value;
  }

  void setReceiptFormat(String format) {
    _selectedReceiptFormat.value = format as PrintFormat;
  }

  void setSelectedReceiptFormat(PrintFormat format) {
    _selectedReceiptFormat.value = format;
  }

  /// Charge le mode d'impression sauvegardé (persiste entre les sessions).
  void _loadPrintMode() {
    try {
      final saved = _printPrefsStorage.read<String>(_printModeStorageKey);
      if (saved != null) {
        _printMode.value = PrintMode.values.firstWhere(
          (m) => m.name == saved,
          orElse: () => PrintMode.preview,
        );
      }
    } catch (_) {}
  }

  void setPrintMode(PrintMode mode) {
    _printMode.value = mode;
    try {
      _printPrefsStorage.write(_printModeStorageKey, mode.name);
    } catch (_) {}
  }

  void setCustomSaleDate(DateTime? date) {
    if (date != null) {
      // Conserver l'heure actuelle quand on sélectionne une date
      final now = DateTime.now();
      _customSaleDate.value = DateTime(
        date.year,
        date.month,
        date.day,
        now.hour,
        now.minute,
        now.second,
      );
    } else {
      _customSaleDate.value = null;
    }
  }

  // Vérifier si l'utilisateur peut antidater les ventes
  bool get canBackdateSales {
    try {
      final authController = Get.find<AuthController>();
      final currentUser = authController.currentUser.value;
      return currentUser?.role.canBackdateSales ?? false;
    } catch (e) {
      print('⚠️ Erreur lors de la vérification des privilèges d\'antidatage: $e');
      return false;
    }
  }

  // Création de vente

  /// Retourne l'ID de la boutique active de façon fiable
  int? _getActiveBoutiqueId() => BoutiqueController.getActiveBoutiqueId();

  Future<bool> createSale() async {
    // Vérifier l'abonnement avant de créer une vente
    final canCreateSale = await verifySubscriptionForWrite(actionName: 'sales_create'.tr);
    if (!canCreateSale) {
      return false;
    }

    // Vérifier qu'une session de caisse est active
    try {
      final cashSessionController = Get.find<CashSessionController>();
      if (!cashSessionController.canMakeSales) {
        SnackbarUtils.showError('sales_no_active_cash_session'.tr);
        Get.toNamed('/cash-session');
        return false;
      }
    } catch (e) {
      // Si le contrôleur n'est pas trouvé, on continue (mode dégradé)
      print('⚠️ Contrôleur de session de caisse non trouvé: $e');
    }

    if (_cartItems.isEmpty) {
      SnackbarUtils.showError('sales_cart_empty'.tr);
      return false;
    }

    clampCartPricesToMinimum();

    _isCreating.value = true;

    try {
      // 🔍 DEBUG: Afficher les valeurs avant création de la vente
      print('=== DEBUG CRÉATION VENTE ===');
      print('Client: ${_selectedCustomer.value?.nomComplet ?? "Aucun"}');
      print('Mode paiement: ${_paymentMode.value}');
      print('Montant remise: ${_discount.value}');
      print('Montant payé: ${_amountPaid.value} (type: ${_amountPaid.value.runtimeType})');
      print('Sous-total panier: $cartSubtotal');
      print('Total panier: $cartTotal');
      if (_selectedCustomer.value != null) {
        final customerDebt = _selectedCustomer.value!.solde < 0 ? -_selectedCustomer.value!.solde : 0.0;
        print('Dette client: $customerDebt');
        print('Total à payer (commande + dette): ${cartTotal + customerDebt}');
      }
      print('===========================');

      // 🔍 DEBUG: Vérifier les remises avant envoi au backend
      for (var item in _cartItems) {
        final discount = item.originalPrice - item.unitPrice;
        if (discount > 0) {
          print('💰 ENVOI REMISE AU BACKEND: ${item.productName} (-${discount.toStringAsFixed(0)} FCFA)');
        }
      }

      final request = CreateSaleRequest(
        clientId: _selectedCustomer.value?.id,
        boutiqueId: _getActiveBoutiqueId(),
        commercialId: _selectedCommercial.value?.id,
        modePaiement: _paymentMode.value,
        montantRemise: _discount.value,
        montantPaye: _amountPaid.value,
        resteVersSolde: _resteVersSolde.value,
        montantTva: tvaAmount,
        tauxTva: _tvaEnabled.value ? (_companyProfile.value?.tvaRate) : null,
        dateVente: _customSaleDate.value,
        details: _cartItems.map((item) {
          final priceDifference = item.originalPrice - item.unitPrice;

          // Si c'est une majoration (prix augmenté), traiter comme prix affiché majoré
          if (priceDifference < 0) {
            return CreateSaleDetailRequest(
              produitId: item.productId,
              quantite: item.quantity,
              prixUnitaire: item.unitPrice, // Prix majoré
              prixAffiche: item.unitPrice, // Même prix affiché
              remiseAppliquee: 0.0, // Pas de remise
              justificationRemise: item.discountJustification,
            );
          }

          // Si c'est une remise (prix réduit)

          return CreateSaleDetailRequest(
            produitId: item.productId,
            quantite: item.quantity,
            prixUnitaire: item.unitPrice, // Prix final après remise
            prixAffiche: item.originalPrice, // Prix original affiché
            remiseAppliquee: priceDifference, // Remise positive
            justificationRemise: item.discountJustification,
          );
        }).toList(),
      );

      final response = await _salesService.createSale(request);

      if (response.success && response.data != null) {
        final sale = response.data!;

        // Sauvegarder la dernière vente créée
        _lastCreatedSale.value = sale;

        // Mettre à jour le solde de la caisse avec le montant payé
        try {
          final cashSessionController = Get.find<CashSessionController>();
          if (cashSessionController.canMakeSales) {
            // Le montant payé inclut l'avance du client (qui n'entre pas en caisse) et
            // ne tient pas compte du reste ajouté au solde : on recharge le solde
            // attendu calculé par le serveur plutôt que d'y ajouter ce montant.
            unawaited(cashSessionController.refreshActiveSessionSilently());
          }
        } catch (e) {
          print('⚠️ Impossible de mettre à jour le solde de caisse: $e');
        }

        // Générer automatiquement le reçu avec les informations d'entreprise
        await _generateReceiptForSale(sale);

        // SnackbarUtils.showSuccess(response.message ?? 'Vente créée avec succès');
        // La vente (surtout à crédit) a modifié le solde du client : on le
        // recharge dans la liste en mémoire avant que clearCart() ne l'oublie.
        final soldCustomerId = _selectedCustomer.value?.id;
        clearCart();
        if (soldCustomerId != null) _refreshSelectedCustomerDebtById(soldCustomerId);
        _searchQuery.value = '';
        saleCreatedTrigger.value++;
        await loadSales(refresh: true);

        // Recharger les stocks après la vente pour mettre à jour les quantités
        await loadStocks();

        // Notifier les autres contrôleurs de mettre à jour leurs données
        _refreshOtherControllers();

        return true;
      } else {
        SnackbarUtils.showError(response.message ?? 'sales_create_error'.tr);
        return false;
      }
    } catch (e) {
      print('Erreur création vente: $e');
      SnackbarUtils.showError('sales_connection_error'.tr);
      return false;
    } finally {
      _isCreating.value = false;
    }
  }

  /// Enregistre le panier comme une commande en attente (proforma), sans
  /// encaissement immédiat — utilisé quand le réglage "séparer commande et
  /// encaissement" est activé (voir CompanyProfile.separateOrderAndCheckout).
  /// Un autre utilisateur encaissera plus tard depuis "Commandes en attente"
  /// (liste des proformas en brouillon), ce qui transforme la commande en
  /// vraie vente au moment du paiement.
  Future<bool> createPendingOrder() async {
    final canCreateSale = await verifySubscriptionForWrite(actionName: 'sales_creer_commande'.tr);
    if (!canCreateSale) return false;

    if (_cartItems.isEmpty) {
      SnackbarUtils.showError('sales_cart_empty'.tr);
      return false;
    }

    clampCartPricesToMinimum();
    _isCreating.value = true;

    try {
      final request = CreateProformaRequest(
        clientId: _selectedCustomer.value?.id,
        modePaiement: _paymentMode.value,
        montantRemise: _discount.value,
        montantTva: tvaAmount,
        tauxTva: _tvaEnabled.value ? (_companyProfile.value?.tvaRate) : null,
        dateVente: _customSaleDate.value,
        details: _cartItems.map((item) {
          final priceDifference = item.originalPrice - item.unitPrice;

          if (priceDifference < 0) {
            return CreateProformaDetailRequest(
              produitId: item.productId,
              quantite: item.quantity,
              prixUnitaire: item.unitPrice,
              prixAffiche: item.unitPrice,
              remiseAppliquee: 0.0,
              justificationRemise: item.discountJustification,
            );
          }

          return CreateProformaDetailRequest(
            produitId: item.productId,
            quantite: item.quantity,
            prixUnitaire: item.unitPrice,
            prixAffiche: item.originalPrice,
            remiseAppliquee: priceDifference,
            justificationRemise: item.discountJustification,
          );
        }).toList(),
      );

      final proformaService = ProformaService(Get.find<AuthService>());
      final response = await proformaService.createProforma(request);

      if (response.success && response.data != null) {
        clearCart();
        _searchQuery.value = '';
        SnackbarHelper.success(
          'sales_order_saved_success'.tr,
          title: 'sales_order_created_title'.tr,
          duration: const Duration(seconds: 3),
        );
        return true;
      } else {
        SnackbarUtils.showError(response.message ?? 'sales_order_create_error'.tr);
        return false;
      }
    } catch (e) {
      print('Erreur création commande en attente: $e');
      SnackbarUtils.showError('sales_connection_error'.tr);
      return false;
    } finally {
      _isCreating.value = false;
    }
  }

  // Génération automatique du reçu après création de vente
  Future<void> _generateReceiptForSale(Sale sale) async {
    try {
      // Vérifier si le profil d'entreprise est disponible
      if (_companyProfile.value == null) {
        print('⚠️ Aucun profil d\'entreprise disponible pour le reçu');
        await _loadCompanyProfile(); // Essayer de recharger
      }

      // Utiliser directement le format sélectionné (est déjà PrintFormat)
      final format = _selectedReceiptFormat.value;

      // Créer la requête de génération de reçu
      final generateRequest = GenerateReceiptRequest(
        saleId: sale.id.toString(),
        format: format,
        includeCompanyInfo: true, // Toujours inclure les infos d'entreprise (mode test utilise des données par défaut)
      );

      // Générer le reçu
      final receiptResponse = await _printingService.generateReceipt(request: generateRequest);

      if (receiptResponse.success && receiptResponse.data != null) {
        print('✅ Reçu généré automatiquement pour la vente ${sale.numeroVente}');

        // Afficher une notification de succès
        SnackbarHelper.success('sales_receipt_created_success'.trParams({'number': sale.numeroVente}), title: 'sales_receipt_created_title'.tr, duration: const Duration(seconds: 3));

        // Vérifier si le client a utilisé son avance pour cette vente
        await _generateAccountUsageReceiptIfNeeded(sale, format);
      } else {
        print('⚠️ Échec de génération du reçu: ${receiptResponse.message}');

        // Afficher une notification d'erreur
        SnackbarHelper.warning('sales_receipt_generation_failed'.trParams({'message': '${receiptResponse.message}'}), title: 'sales_receipt_generation_failed_title'.tr, duration: const Duration(seconds: 4));
      }
    } catch (e) {
      print('❌ Erreur lors de la génération automatique du reçu: $e');
      // Ne pas faire échouer la vente si la génération du reçu échoue
    }
  }

  /// Génère un reçu de suivi de compte si le client a utilisé son avance
  /// Cette méthode prépare le reçu mais ne l'imprime pas automatiquement
  Future<void> _generateAccountUsageReceiptIfNeeded(Sale sale, PrintFormat format) async {
    try {
      // Vérifier si le client existe et a utilisé son avance
      if (sale.client == null) return;

      // Le client a utilisé son avance si avanceUtilisee > 0 (calculé et stocké
      // par le backend lors de la création de la vente). montantTotal - montantPaye
      // est la DETTE restante, pas l'avance utilisée : une vente à crédit pur sans
      // avance a aussi montantPaye < montantTotal, ce qui déclenchait ce reçu à tort.
      final usedAccountBalance = sale.avanceUtilisee;

      if (usedAccountBalance <= 0) {
        print('ℹ️ Pas d\'utilisation d\'avance pour cette vente');
        return;
      }

      print('💰 Le client a utilisé ${usedAccountBalance.toStringAsFixed(0)} FCFA de son avance');

      // Récupérer le compte client pour obtenir les soldes avant/après
      final accountData = await getCustomerAccount(sale.client!.id);
      if (accountData == null) {
        print('⚠️ Impossible de récupérer le compte client pour le reçu de suivi');
        return;
      }

      final balances = _resolveSaleBalances(accountData, sale.id, usedAccountBalance);
      final initialBalance = balances.avant;
      final finalBalance = balances.apres;

      // Créer le reçu de suivi de compte sans l'imprimer
      // L'utilisateur pourra l'imprimer manuellement depuis le détail de la vente
      if (_companyProfile.value == null) {
        await _loadCompanyProfile();
      }

      if (_companyProfile.value != null) {
        final accountUsageReceipt = Receipt.fromAccountUsage(
          clientId: sale.client!.id,
          customer: sale.client!,
          usedAmount: usedAccountBalance,
          initialBalance: initialBalance,
          finalBalance: finalBalance,
          companyInfo: _companyProfile.value!,
          saleReference: sale.numeroVente,
          format: format,
        );

        // Stocker le reçu de suivi pour impression manuelle ultérieure
        _pendingAccountUsageReceipt.value = accountUsageReceipt;

        print('✅ Reçu de suivi de compte préparé pour la vente ${sale.numeroVente}');
      }
    } catch (e) {
      print('❌ Erreur lors de la génération du reçu de suivi de compte: $e');
      // Ne pas faire échouer la vente si la génération du reçu échoue
    }
  }

  /// Vérifie si une vente a utilisé l'avance du client
  bool saleUsedAccountBalance(Sale sale) {
    return sale.avanceUtilisee > 0;
  }

  /// Retrouve le solde du compte juste avant/après une vente donnée, à partir
  /// de l'historique des transactions (`soldeApres` est figé au moment de
  /// l'écriture, donc fiable même si le solde actuel du compte a changé
  /// depuis à cause de ventes plus récentes).
  ///
  /// BUG CORRIGÉ (1) : l'ancien calcul prenait `soldeActuel + avanceUtilisee`
  /// comme solde avant. C'est faux dès que la vente a AUSSI créé de la dette
  /// (avance insuffisante pour couvrir tout le montant) : le solde après
  /// n'est alors pas juste "solde avant − avance utilisée", il intègre aussi
  /// la dette ajoutée. En plus, `soldeActuel` reflète le solde ACTUEL du
  /// compte, pas celui juste après cette vente précise — si une autre vente
  /// a eu lieu entre-temps (reçu généré avec un peu de retard, ventes
  /// rapprochées), le calcul se basait sur un solde déjà périmé.
  ///
  /// BUG CORRIGÉ (2) : une vente crée PLUSIEURS lignes dans l'historique
  /// (achat, paiement(s), avance utilisée, reste ajouté...) qui partagent
  /// TOUTES le même `soldeApres` (figé une seule fois côté serveur, voir
  /// sales.js). Prendre "la ligne suivante" après celle d'utilisation
  /// d'avance pouvait donc retomber sur une autre ligne de CETTE MÊME
  /// vente — donnant solde avant = solde après. Il faut sauter par-dessus
  /// TOUTES les lignes de cette vente, pas juste la première trouvée.
  ({double avant, double apres}) _resolveSaleBalances(
    Map<String, dynamic> accountData,
    int saleId,
    double avanceUtilisee,
  ) {
    final compteData = accountData['compte'] as Map<String, dynamic>?;
    final soldeActuel = (compteData?['soldeActuel'] as num?)?.toDouble() ?? 0.0;
    final transactions = accountData['transactions'] as List?;

    if (transactions != null) {
      final saleIndices = <int>[
        for (var i = 0; i < transactions.length; i++)
          if (transactions[i] is Map && transactions[i]['referenceType'] == 'vente' && transactions[i]['referenceId'] == saleId) i,
      ];

      if (saleIndices.isNotEmpty) {
        // Toutes identiques : n'importe laquelle donne le solde après la vente.
        final apres = (transactions[saleIndices.first]['soldeApres'] as num).toDouble();
        // La liste est triée du plus récent au plus ancien : la ligne juste
        // après la DERNIÈRE ligne de cette vente (donc la plus ancienne des
        // siennes) est la dernière écriture AVANT cette vente.
        final lastIndex = saleIndices.reduce((a, b) => a > b ? a : b);
        final avant = lastIndex + 1 < transactions.length ? (transactions[lastIndex + 1]['soldeApres'] as num).toDouble() : apres + avanceUtilisee;
        return (avant: avant, apres: apres);
      }
    }

    // Repli (transaction hors de la fenêtre des 20 dernières, par ex. reçu
    // réimprimé longtemps après) : approximation, correcte seulement si la
    // vente n'a pas aussi créé de dette.
    return (avant: soldeActuel + avanceUtilisee, apres: soldeActuel);
  }

  /// Génère et imprime un reçu de suivi de compte pour une vente donnée
  Future<void> printAccountUsageReceipt(Sale sale, {PrintFormat? format}) async {
    try {
      if (sale.client == null) {
        SnackbarUtils.showInfo('sales_no_client_for_sale'.tr);
        return;
      }

      if (sale.avanceUtilisee <= 0) {
        SnackbarUtils.showInfo('sales_no_advance_used'.tr);
        return;
      }

      // Récupérer le compte client pour obtenir le solde actuel
      final accountData = await getCustomerAccount(sale.client!.id);
      if (accountData == null) {
        SnackbarUtils.showError('sales_fetch_client_account_error'.tr);
        return;
      }

      // Calculer les soldes avant et après la vente
      final balances = _resolveSaleBalances(accountData, sale.id, sale.avanceUtilisee);
      final balanceBeforeSale = balances.avant;
      final currentBalance = balances.apres;

      if (_companyProfile.value == null) {
        await _loadCompanyProfile();
      }

      if (_companyProfile.value == null) {
        SnackbarUtils.showError('company_settings_not_configured'.tr);
        return;
      }

      final printFormat = format ?? _selectedReceiptFormat.value;

      // Générer le reçu de suivi
      final printingController = Get.find<PrintingController>();
      await printingController.generateAccountUsageReceipt(
        clientId: sale.client!.id,
        customer: sale.client!,
        usedAmount: sale.avanceUtilisee,
        initialBalance: balanceBeforeSale,
        finalBalance: currentBalance,
        saleReference: sale.numeroVente,
        format: printFormat,
      );

      SnackbarUtils.showSuccess('sales_followup_receipt_generated'.tr);
    } catch (e) {
      print('❌ Erreur lors de l\'impression du reçu de suivi: $e');
      SnackbarUtils.showError('sales_followup_receipt_print_error'.tr);
    }
  }

  // Méthode pour rafraîchir les autres contrôleurs après une vente
  void _refreshOtherControllers() {
    try {
      // Rafraîchir le contrôleur de produits si disponible
      if (Get.isRegistered<ProductController>()) {
        final productController = Get.find<ProductController>();
        productController.loadProducts(refresh: true);
        print('✅ ProductController rafraîchi');
      }

      // Rafraîchir le contrôleur d'inventaire si disponible
      if (Get.isRegistered<InventoryController>()) {
        final inventoryController = Get.find<InventoryController>();
        inventoryController.loadStocks(refresh: true);
        print('✅ InventoryController rafraîchi');
      }

      // CORRECTION: Rafraîchir le contrôleur des comptes après une vente
      try {
        // Importer le contrôleur des comptes
        final accountController = Get.find<dynamic>();
        if (accountController.runtimeType.toString().contains('AccountController')) {
          accountController.refreshAll();
          print('✅ AccountController rafraîchi après vente');
        }
      } catch (e) {
        // Si le contrôleur n'est pas encore chargé, essayer de l'importer
        try {
          // Import dynamique pour éviter les dépendances circulaires
          print('🔄 Tentative de rafraîchissement des comptes...');
        } catch (e2) {
          print('ℹ️ AccountController non disponible (normal si module non ouvert)');
        }
      }
    } catch (e) {
      print('⚠️ Erreur lors du rafraîchissement des contrôleurs: $e');
    }
  }

  // Annulation
  Future<bool> cancelSale(int saleId) async {
    // Vérifier l'abonnement avant d'annuler une vente
    final canCancelSale = await verifySubscriptionForWrite(actionName: 'sales_annuler_vente'.tr);
    if (!canCancelSale) {
      return false;
    }

    _isLoading.value = true;

    try {
      final response = await _salesService.cancelSale(saleId);

      if (response.success) {
        SnackbarUtils.showSuccess(response.message ?? 'sales_cancel_success'.tr);
        await loadSales(refresh: true);

        // L'annulation rembourse le client depuis la caisse : le solde de la
        // session change, ainsi que le stock des produits de la vente. Sans ce
        // rafraîchissement, l'app bar et les listes gardaient les anciennes
        // valeurs jusqu'au prochain chargement manuel.
        await _rafraichirApresAnnulation();
        return true;
      } else {
        SnackbarUtils.showError(response.message ?? 'sales_cancel_error'.tr);
        return false;
      }
    } catch (e) {
      SnackbarUtils.showError('sales_cancel_error'.tr);
      return false;
    } finally {
      _isLoading.value = false;
    }
  }

  /// Annule certains articles d'une vente (la vente reste, avec un total réduit).
  /// Si ce sont les derniers articles actifs, la vente entière est annulée.
  Future<bool> cancelSaleItems(int saleId, List<int> detailIds) async {
    final canCancel = await verifySubscriptionForWrite(actionName: 'sales_annuler_article_vente'.tr);
    if (!canCancel) {
      return false;
    }

    _isLoading.value = true;

    try {
      final response = await _salesService.cancelSaleItems(saleId, detailIds);

      if (response.success) {
        SnackbarUtils.showSuccess(response.message ?? 'sales_cancel_items_success'.tr);
        await loadSales(refresh: true);
        await _rafraichirApresAnnulation();
        return true;
      } else {
        SnackbarUtils.showError(response.message ?? 'sales_cancel_items_error'.tr);
        return false;
      }
    } catch (e) {
      SnackbarUtils.showError('sales_cancel_items_error'.tr);
      return false;
    } finally {
      _isLoading.value = false;
    }
  }

  /// Remplace un article d'une vente par un autre produit (annule l'ancien,
  /// ajoute le nouveau, règle l'écart de prix).
  Future<bool> replaceSaleItem(
    int saleId, {
    required int detailId,
    required int produitId,
    required double quantite,
    double montantVerse = 0,
  }) async {
    final canReplace = await verifySubscriptionForWrite(actionName: 'sales_remplacer_article_vente'.tr);
    if (!canReplace) {
      return false;
    }

    _isLoading.value = true;

    try {
      final response = await _salesService.replaceSaleItem(
        saleId,
        detailId: detailId,
        produitId: produitId,
        quantite: quantite,
        montantVerse: montantVerse,
      );

      if (response.success) {
        SnackbarUtils.showSuccess(response.message ?? 'sales_replace_item_success'.tr);
        await loadSales(refresh: true);
        await _rafraichirApresAnnulation();
        return true;
      } else {
        SnackbarUtils.showError(response.message ?? 'sales_replace_item_error'.tr);
        return false;
      }
    } catch (e) {
      SnackbarUtils.showError('sales_replace_item_error'.tr);
      return false;
    } finally {
      _isLoading.value = false;
    }
  }

  /// Recharge les données impactées par une annulation de vente.
  ///
  /// Chaque contrôleur est optionnel : selon l'écran d'où part l'annulation,
  /// tous ne sont pas forcément instanciés. On isole donc chaque appel pour
  /// qu'un contrôleur absent n'empêche pas les autres de se rafraîchir.
  Future<void> _rafraichirApresAnnulation() async {
    // Solde de la session de caisse (affiché dans l'app bar)
    try {
      await Get.find<CashSessionController>().loadActiveSession();
    } catch (_) {}

    // Stock des produits restauré par l'annulation
    try {
      await Get.find<ProductController>().refreshProducts();
    } catch (_) {}

    // Indicateurs du tableau de bord
    try {
      await Get.find<DashboardController>().refresh();
    } catch (_) {}
  }

  // Filtres
  void setStatusFilter(String status) {
    _statusFilter.value = status;
    _searchQuery.value = '';
    loadSales(refresh: true);
  }

  void setPaymentModeFilter(String mode) {
    _paymentModeFilter.value = mode;
    _searchQuery.value = '';
    loadSales(refresh: true);
  }

  void setDateFilter(DateTime? startDate, DateTime? endDate) {
    print('📅 [CONTROLLER] setDateFilter appelé: startDate=$startDate, endDate=$endDate');
    _startDateFilter.value = startDate;
    _endDateFilter.value = endDate;
    _searchQuery.value = '';
    print('🔧 [CONTROLLER] Filtres définis, appel loadSales(refresh: true)');
    loadSales(refresh: true);
  }

  void setVendeurFilter(int vendeurId) {
    _vendeurIdFilter.value = vendeurId;
    _searchQuery.value = '';
    loadSales(refresh: true);
  }

  void setCommercialFilter(int commercialId) {
    _commercialIdFilter.value = commercialId;
    _searchQuery.value = '';
    loadSales(refresh: true);
  }

  void clearFilters() {
    _statusFilter.value = '';
    _paymentModeFilter.value = '';
    _startDateFilter.value = null;
    _endDateFilter.value = null;
    _vendeurIdFilter.value = 0;
    _commercialIdFilter.value = 0;
    _searchQuery.value = '';
    loadSales(refresh: true);
  }

  /// Récupère le compte d'un client
  Future<Map<String, dynamic>?> getCustomerAccount(int clientId) async {
    try {
      final token = await Get.find<AuthService>().getToken();
      if (token == null) return null;

      final response = await http.get(
        Uri.parse('${Get.find<ApiService>().baseUrl}/customers/$clientId/account'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      );

      if (response.statusCode == 200) {
        final jsonData = json.decode(response.body);
        if (jsonData['success'] == true) {
          return jsonData['data'] as Map<String, dynamic>;
        }
      }
      return null;
    } catch (e) {
      print('Erreur lors de la récupération du compte client: $e');
      return null;
    }
  }
}
