import '../../../core/utils/quantity_utils.dart';
import 'package:flutter/material.dart';
import 'dart:typed_data';
import 'package:get/get.dart';
import 'package:printing/printing.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../../core/utils/snackbar_utils.dart';
import '../models/models.dart';
import '../services/printing_service.dart';
import '../services/receipt_preview_service.dart';
import '../../company_settings/services/company_settings_service.dart';
import '../../company_settings/models/company_profile.dart';
import '../../../core/services/auth_service.dart';
import '../../customers/models/customer.dart';

/// Contrôleur pour la gestion des impressions et réimpressions
class PrintingController extends GetxController {
  final PrintingService _printingService = Get.find<PrintingService>();
  final ReceiptPreviewService _previewService = Get.put(ReceiptPreviewService());
  final CompanySettingsService _companyService = CompanySettingsService(Get.find<AuthService>());

  // État des reçus
  final RxList<Receipt> _receipts = <Receipt>[].obs;
  final Rx<Receipt?> _currentReceipt = Rx<Receipt?>(null);
  final RxBool _isLoading = false.obs;
  final RxBool _isSearching = false.obs;
  final RxBool _isGenerating = false.obs;

  // État de la recherche
  final RxString _searchQuery = ''.obs;
  final Rx<ReceiptAdvancedFilter> _currentFilter = ReceiptAdvancedFilter.empty().obs;
  final RxInt _currentPage = 1.obs;
  final RxInt _totalPages = 1.obs;
  final RxBool _hasMoreData = true.obs;
  final RxInt _totalReceipts = 0.obs;
  final Rx<ReceiptFilterPreset?> _activePreset = Rx<ReceiptFilterPreset?>(null);

  // Contrôleurs de texte pour la recherche
  final TextEditingController searchController = TextEditingController();
  final TextEditingController saleNumberController = TextEditingController();
  final TextEditingController customerNameController = TextEditingController();

  // État du profil d'entreprise
  final Rx<CompanyProfile?> _companyProfile = Rx<CompanyProfile?>(null);

  // État de la prévisualisation
  final Rx<PrintFormat> _selectedFormat = PrintFormat.thermal.obs;
  final RxString _previewContent = ''.obs;

  // Getters
  List<Receipt> get receipts => _receipts;
  Receipt? get currentReceipt => _currentReceipt.value;
  bool get isLoading => _isLoading.value;
  bool get isSearching => _isSearching.value;
  bool get isGenerating => _isGenerating.value;

  String get searchQuery => _searchQuery.value;
  ReceiptAdvancedFilter get currentFilter => _currentFilter.value;
  int get currentPage => _currentPage.value;
  int get totalPages => _totalPages.value;
  bool get hasMoreData => _hasMoreData.value;

  CompanyProfile? get companyProfile => _companyProfile.value;
  PrintFormat get selectedFormat => _selectedFormat.value;
  String get previewContent => _previewContent.value;

  // Alias pour compatibilité avec les vues
  Receipt? get selectedReceipt => _currentReceipt.value;
  bool get isReprinting => _isGenerating.value;

  // Getters pour la recherche et pagination
  int get totalReceipts => _totalReceipts.value;
  ReceiptFilterPreset? get activePreset => _activePreset.value;
  bool get hasActiveFilters => _currentFilter.value.hasFilters;
  int get activeFiltersCount => _currentFilter.value.activeFiltersCount;
  bool get hasMorePages => _hasMoreData.value;
  bool get hasPreviousPages => _currentPage.value > 1;

  @override
  void onInit() {
    super.onInit();
    _loadCompanyProfile();
    // Désactiver temporairement le chargement automatique des reçus pour éviter l'erreur
    // searchReceipts();
  }

  /// Charge le profil d'entreprise
  Future<void> _loadCompanyProfile() async {
    try {
      final response = await _companyService.getCompanyProfile();
      if (response.success && response.data != null) {
        _companyProfile.value = response.data;
        print(' Profil d\'entreprise chargé pour l\'impression');
      } else {
        print('⚠️ Aucun profil d\'entreprise configuré');
      }
    } catch (e) {
      print(' Erreur lors du chargement du profil d\'entreprise: $e');
    }
  }

  /// Recherche des reçus
  Future<void> searchReceipts({bool refresh = false}) async {
    if (refresh) {
      _currentPage.value = 1;
      _hasMoreData.value = true;
      _receipts.clear();
    }

    if (!_hasMoreData.value) return;

    _isSearching.value = true;

    try {
      final searchCriteria = ReceiptSearchCriteria(
        saleNumber: _searchQuery.value.isNotEmpty ? _searchQuery.value : null,
        customerName: _currentFilter.value.customerNamePattern,
        startDate: _currentFilter.value.dateRange?.start,
        endDate: _currentFilter.value.dateRange?.end,
        isReprint: _currentFilter.value.reprintStatus == ReprintStatus.reprintsOnly,
      );

      final sortOptions = ReceiptSortOptions.defaultSort();

      final paginationOptions = ReceiptPaginationOptions(
        page: _currentPage.value,
        limit: 20,
      );

      final request = ReceiptSearchRequest(
        criteria: searchCriteria,
        sortOptions: sortOptions,
        paginationOptions: paginationOptions,
      );

      final response = await _printingService.searchReceipts(request: request);

      if (response.success && response.data != null) {
        final searchResponse = response.data!;

        if (refresh) {
          _receipts.assignAll(searchResponse.receipts);
        } else {
          _receipts.addAll(searchResponse.receipts);
        }

        _currentPage.value = searchResponse.currentPage;
        _totalPages.value = searchResponse.totalPages;
        _hasMoreData.value = searchResponse.hasNextPage;
        _totalReceipts.value = searchResponse.totalCount;
      } else {
        SnackbarUtils.showError(response.message ?? 'printing_erreur_lors_recherche_recus_2'.tr);
      }
    } catch (e) {
      print(' Erreur recherche reçus: $e');

      // Gestion spécifique des erreurs de cast
      if (e.toString().contains('type \'Null\' is not a subtype of type \'String\'')) {
        SnackbarUtils.showError('printing_donnees_recus_corrompues_contactez_administrateur'.tr);
      } else if (e.toString().contains('Connection refused') || e.toString().contains('Failed host lookup')) {
        SnackbarUtils.showError('printing_impossible_se_connecter_serveur_recus'.tr);
      } else {
        SnackbarUtils.showError('printing_erreur_lors_recherche_recus'.trParams({'substring': '${e.toString().substring(0, 50)}'}));
      }
    } finally {
      _isSearching.value = false;
    }
  }

  /// Charge plus de reçus (pagination)
  Future<void> loadMoreReceipts() async {
    if (_hasMoreData.value && !_isSearching.value) {
      _currentPage.value++;
      await searchReceipts();
    }
  }

  /// Récupère un reçu par son ID
  Future<void> getReceiptById(String receiptId) async {
    _isLoading.value = true;

    try {
      final response = await _printingService.getReceiptById(receiptId);
      if (response.success && response.data != null) {
        _currentReceipt.value = response.data;
      } else {
        SnackbarUtils.showError(response.message ?? 'printing_erreur_lors_recuperation_recu'.tr);
      }
    } catch (e) {
      SnackbarUtils.showError('printing_erreur_lors_recuperation_recu'.tr);
      print(' Erreur récupération reçu: $e');
    } finally {
      _isLoading.value = false;
    }
  }

  /// Récupère un reçu par ID de vente
  Future<void> getReceiptBySaleId(String saleId) async {
    _isLoading.value = true;

    try {
      final response = await _printingService.getReceiptBySaleId(saleId);
      if (response.success && response.data != null) {
        _currentReceipt.value = response.data;
      } else {
        SnackbarUtils.showError(response.message ?? 'printing_aucun_recu_trouve_vente'.tr);
      }
    } catch (e) {
      SnackbarUtils.showError('printing_erreur_lors_recuperation_recu'.tr);
      print(' Erreur récupération reçu par vente: $e');
    } finally {
      _isLoading.value = false;
    }
  }

  /// Génère un nouveau reçu pour une vente
  Future<bool> generateReceiptForSale(String saleId, {PrintFormat? format, CompanyProfile? companyProfile}) async {
    _isGenerating.value = true;

    try {
      // Utiliser le profil d'entreprise passé en paramètre s'il est disponible
      if (companyProfile != null) {
        _companyProfile.value = companyProfile;
        // Définir le profil partagé pour le service d'impression
        PrintingService.setCompanyProfile(companyProfile);
        print('📋 Utilisation du profil d\'entreprise fourni: ${companyProfile.name}');
      } else {
        SnackbarUtils.showError('printing_company_profile_not_configured_full'.tr);
        return false;
      }

      final request = GenerateReceiptRequest(
        saleId: saleId,
        format: format ?? _selectedFormat.value,
        includeCompanyInfo: true, // Toujours inclure les infos d'entreprise
      );

      final response = await _printingService.generateReceipt(request: request);

      if (response.success && response.data != null) {
        // Stocker le reçu généré
        _currentReceipt.value = response.data!.receipt;

        // SnackbarUtils.showSuccess('Reçu généré avec succès');

        // Rafraîchir la liste des reçus
        await searchReceipts(refresh: true);

        return true;
      } else {
        SnackbarUtils.showError(response.message ?? 'printing_erreur_lors_generation_recu'.tr);
        return false;
      }
    } catch (e) {
      SnackbarUtils.showError('printing_erreur_lors_generation_recu'.tr);
      print(' Erreur génération reçu: $e');
      return false;
    } finally {
      _isGenerating.value = false;
    }
  }

  /// Génère la prévisualisation d'un reçu
  Widget generatePreview(Receipt receipt, PrintFormat format) {
    try {
      _selectedFormat.value = format;

      return _previewService.createPreviewWidget(
        receipt: receipt.copyWith(format: format),
        showFormatInfo: true,
      );
    } catch (e) {
      SnackbarUtils.showError('printing_erreur_lors_generation_previsualisation'.tr);
      print(' Erreur prévisualisation: $e');
      return Center(
        child: Text('printing_erreur_previsualisation'.tr),
      );
    }
  }

  /// Met à jour la requête de recherche
  void setSearchQuery(String query) {
    _searchQuery.value = query;
  }

  /// Applique les filtres de recherche
  void applyFilter(ReceiptAdvancedFilter filter) {
    _currentFilter.value = filter;
    searchReceipts(refresh: true);
  }

  /// Efface les filtres
  void clearFilters() {
    _currentFilter.value = ReceiptAdvancedFilter.empty();
    _searchQuery.value = '';
    searchReceipts(refresh: true);
  }

  /// Change le format sélectionné
  void setSelectedFormat(PrintFormat format) {
    _selectedFormat.value = format;
  }

  /// Rafraîchit le profil d'entreprise
  Future<void> refreshCompanyProfile() async {
    await _loadCompanyProfile();
  }

  /// Efface le reçu actuel
  void clearCurrentReceipt() {
    _currentReceipt.value = null;
    _previewContent.value = '';
  }

  /// Sélectionne un reçu pour affichage détaillé
  void selectReceipt(Receipt receipt) {
    _currentReceipt.value = receipt;
  }

  /// Vérifie si un reçu peut être réimprimé
  bool canReprintReceipt(Receipt receipt) {
    // Logique métier pour déterminer si un reçu peut être réimprimé
    // Par exemple, vérifier les permissions, l'âge du reçu, etc.
    return true; // Pour l'instant, tous les reçus peuvent être réimprimés
  }

  /// Obtient la liste des formats disponibles
  List<PrintFormat> getAvailableFormats() {
    return PrintFormat.values;
  }

  /// Méthodes pour la gestion des filtres prédéfinis
  List<ReceiptFilterPreset> getAvailablePresets() {
    return ReceiptFilterPreset.values;
  }

  void applyPresetFilter(ReceiptFilterPreset preset) {
    _activePreset.value = preset;
    _currentFilter.value = preset.apply();
    searchReceipts(refresh: true);
  }

  /// Méthodes de recherche et filtrage
  void clearSearchCriteria() {
    searchController.clear();
    saleNumberController.clear();
    customerNameController.clear();
    _searchQuery.value = '';
    _currentFilter.value = ReceiptAdvancedFilter.empty();
    _activePreset.value = null;
    searchReceipts(refresh: true);
  }

  void updateSearchCriteria({
    String? saleNumber,
    String? customerName,
  }) {
    _searchQuery.value = saleNumber ?? '';
    _currentFilter.value = _currentFilter.value.copyWith(
      saleNumberPattern: saleNumber?.isNotEmpty == true ? saleNumber : null,
      customerNamePattern: customerName?.isNotEmpty == true ? customerName : null,
    );
  }

  /// Méthodes de pagination
  void loadNextPage() {
    if (_hasMoreData.value && !_isSearching.value) {
      _currentPage.value++;
      searchReceipts();
    }
  }

  void loadPreviousPage() {
    if (_currentPage.value > 1 && !_isSearching.value) {
      _currentPage.value--;
      searchReceipts();
    }
  }

  /// Méthode de rafraîchissement
  Future<void> refresh() async {
    await searchReceipts(refresh: true);
  }

  /// Imprime directement le reçu sur l'imprimante avec boîte de dialogue
  Future<void> printReceiptDirect(Receipt receipt) async {
    try {
      print('️ Impression du reçu ${receipt.saleNumber}');

      // Générer le PDF du reçu
      final pdf = await _generateReceiptPdf(receipt);

      // Afficher la boîte de dialogue d'impression et imprimer
      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => pdf,
        name: 'printing_recu'.trParams({'saleNumber': '${receipt.saleNumber}'}),
      );

      print(' Impression lancée');
    } catch (e) {
      print(' Erreur impression directe: $e');
      SnackbarUtils.showError('printing_erreur_lors_impression'.trParams({'e': '${e}'}));
    }
  }

  /// Génère le PDF du reçu en utilisant les templates prédéfinis
  Future<Uint8List> _generateReceiptPdf(Receipt receipt) async {
    try {
      // Générer directement un PDF formaté selon les templates prédéfinis
      return await _generateFallbackPdf(receipt);
    } catch (e) {
      print(' Erreur génération PDF: $e');
      rethrow;
    }
  }

  /// Génère un PDF de secours si la génération normale échoue
  Future<Uint8List> _generateFallbackPdf(Receipt receipt) async {
    final pdf = pw.Document();

    // Déterminer la taille de la page selon le format
    late PdfPageFormat pageFormat;
    switch (_selectedFormat.value) {
      case PrintFormat.thermal:
        pageFormat = PdfPageFormat.roll80;
        break;
      case PrintFormat.a5:
        pageFormat = PdfPageFormat.a5;
        break;
      case PrintFormat.a4:
        pageFormat = PdfPageFormat.a4;
        break;
      case PrintFormat.matriciel:
        pageFormat = const PdfPageFormat(595.28, 2834.65); // Continu 210mm x 1000mm
        break;
    }

    pdf.addPage(
      pw.Page(
        pageFormat: pageFormat,
        // Marge plus généreuse pour le matriciel : la zone non imprimable
        // réelle d'une imprimante à aiguilles peut dépasser une marge trop
        // fine et rogner le bord droit.
        margin: _selectedFormat.value == PrintFormat.matriciel ? const pw.EdgeInsets.all(20) : const pw.EdgeInsets.all(8),
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              // En-tête
              pw.Text(
                _companyProfile.value?.name ?? 'ENTREPRISE',
                style: pw.TextStyle(
                  fontSize: 12,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              if (_companyProfile.value?.address.isNotEmpty == true) pw.Text(_companyProfile.value!.address, style: pw.TextStyle(fontSize: 8)),
              if (_companyProfile.value?.location?.isNotEmpty == true) pw.Text(_companyProfile.value!.location!, style: pw.TextStyle(fontSize: 8)),
              if (_companyProfile.value?.phone?.isNotEmpty == true) pw.Text('Tel: ${_companyProfile.value!.phone}', style: pw.TextStyle(fontSize: 8)),
              if (_companyProfile.value?.nuiRccm?.isNotEmpty == true) pw.Text('NUI/RCCM: ${_companyProfile.value!.nuiRccm}', style: pw.TextStyle(fontSize: 8)),
              pw.SizedBox(height: 6),

              // Titre reçu
              pw.Text(
                receipt.saleNumber.startsWith('DEP-')
                    ? 'Recu d\'approvisionnement'
                    : receipt.saleNumber.startsWith('SUI-')
                        ? 'printing_recu_suivi_compte'.tr
                        : receipt.isProforma
                            ? 'Facture proforma'
                            : 'printing_recu_vente'.tr,
                style: pw.TextStyle(
                  fontSize: 11,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 8),

              // Informations du reçu
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    receipt.saleNumber.startsWith('DEP-')
                        ? 'printing_n_depot'.trParams({'saleNumber': '${receipt.saleNumber}'})
                        : receipt.saleNumber.startsWith('SUI-')
                            ? 'N° Suivi: ${receipt.saleNumber}'
                            : 'printing_n_vente'.trParams({'saleNumber': '${receipt.saleNumber}'}),
                    style: pw.TextStyle(fontSize: 9),
                  ),
                  pw.Text('inventory_date'.trParams({'date': '${receipt.saleDate.day.toString().padLeft(2, '0')}/${receipt.saleDate.month.toString().padLeft(2, '0')}/${receipt.saleDate.year}'}), style: pw.TextStyle(fontSize: 9)),
                  pw.Text('Heure: ${receipt.saleDate.hour.toString().padLeft(2, '0')}:${receipt.saleDate.minute.toString().padLeft(2, '0')}', style: pw.TextStyle(fontSize: 9)),
                  if (receipt.customer != null) pw.Text('printing_client'.trParams({'nomComplet': '${receipt.customer!.nomComplet}'}), style: pw.TextStyle(fontSize: 9)),
                ],
              ),
              pw.SizedBox(height: 8),

              // Ligne de séparation
              pw.Divider(),
              pw.SizedBox(height: 4),

              // Articles ou Détails d'approvisionnement/suivi
              if (receipt.saleNumber.startsWith('DEP-') || receipt.saleNumber.startsWith('SUI-'))
                // Pour les approvisionnements et suivis de compte
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text('plain_details_colon'.tr, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                    pw.SizedBox(height: 8),
                    pw.Text('Solde initial: ${receipt.items.first.displayPrice.toStringAsFixed(0)} FCFA', style: pw.TextStyle(fontSize: 9)),
                    pw.SizedBox(height: 4),
                    pw.Text('Solde final: ${receipt.items.first.discountAmount.toStringAsFixed(0)} FCFA', style: pw.TextStyle(fontSize: 9)),
                    if (receipt.saleNumber.startsWith('SUI-') && receipt.items.first.productReference.isNotEmpty) ...[
                      pw.SizedBox(height: 4),
                      pw.Text(receipt.items.first.productReference, style: pw.TextStyle(fontSize: 9)),
                    ],
                    pw.SizedBox(height: 8),
                  ],
                )
              else
              // Articles pour ventes normales
              if (receipt.items.isNotEmpty)
                pw.Column(
                  children: [
                    pw.Table(
                      border: pw.TableBorder.all(width: 0.5),
                      children: [
                        // En-tête
                        pw.TableRow(
                          children: [
                            pw.Padding(
                              padding: pw.EdgeInsets.all(3),
                              child: pw.Text('quick_billing_col_designation'.tr, style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                            ),
                            pw.Padding(
                              padding: pw.EdgeInsets.all(3),
                              child: pw.Text('quick_billing_col_qty'.tr, style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                            ),
                            pw.Padding(
                              padding: pw.EdgeInsets.all(3),
                              child: pw.Text('P.U.', style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                            ),
                            pw.Padding(
                              padding: pw.EdgeInsets.all(3),
                              child: pw.Text('suppliers_transaction_amount'.tr, style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                            ),
                          ],
                        ),
                        // Articles
                        ...receipt.items.map((item) => pw.TableRow(
                              children: [
                                pw.Padding(
                                  padding: pw.EdgeInsets.all(3),
                                  child: pw.Text(item.productName.length > 20 ? '${item.productName.substring(0, 17)}...' : item.productName, style: pw.TextStyle(fontSize: 8)),
                                ),
                                pw.Padding(
                                  padding: pw.EdgeInsets.all(3),
                                  child: pw.Text(formatQty(item.quantity), style: pw.TextStyle(fontSize: 8)),
                                ),
                                pw.Padding(
                                  padding: pw.EdgeInsets.all(3),
                                  child: pw.Text('${item.unitPrice.toStringAsFixed(0)}', style: pw.TextStyle(fontSize: 8)),
                                ),
                                pw.Padding(
                                  padding: pw.EdgeInsets.all(3),
                                  child: pw.Text('${item.totalPrice.toStringAsFixed(0)}', style: pw.TextStyle(fontSize: 8)),
                                ),
                              ],
                            )),
                      ],
                    ),
                    pw.SizedBox(height: 8),
                  ],
                ),

              // Ligne de séparation
              pw.Divider(),
              pw.SizedBox(height: 4),

              // Totaux
              if (receipt.saleNumber.startsWith('DEP-'))
                // Pour les approvisionnements
                pw.Row(
                  children: [
                    pw.Text('printing_montant_verse'.tr, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11)),
                    pw.Spacer(),
                    pw.Text('${receipt.totalAmount.toStringAsFixed(0)} FCFA', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11)),
                  ],
                )
              else if (receipt.saleNumber.startsWith('SUI-'))
                // Pour les suivis de compte
                pw.Row(
                  children: [
                    pw.Text('printing_montant_utilise'.tr, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11)),
                    pw.SizedBox(width: 5),
                    pw.Text('${receipt.totalAmount.toStringAsFixed(0)} FCFA', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11)),
                  ],
                )
              else
                // Pour les ventes normales
                pw.Column(
                  children: [
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text('plain_total_colon'.tr, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                        pw.Text('${receipt.totalAmount.toStringAsFixed(0)} FCFA', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                      ],
                    ),
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text('printing_paye'.tr, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                        pw.Text('${receipt.paidAmount.toStringAsFixed(0)} FCFA', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                      ],
                    ),
                    if (receipt.remainingAmount > 0)
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Text('Reste:', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                          pw.Text('${receipt.remainingAmount.toStringAsFixed(0)} FCFA', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                        ],
                      )
                    else if (receipt.paidAmount > receipt.totalAmount)
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Text('Monnaie:', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                          pw.Text('${(receipt.paidAmount - receipt.totalAmount).toStringAsFixed(0)} FCFA', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                        ],
                      ),
                  ],
                ),
              pw.SizedBox(height: 8),

              // Pied de page
              pw.Divider(),
              pw.SizedBox(height: 20),
            ],
          );
        },
      ),
    );

    return Uint8List.fromList(await pdf.save());
  }

  /// Génère et imprime un reçu d'approvisionnement de compte client
  Future<bool> generateDepositReceipt({
    required int clientId,
    required Customer customer,
    required double depositAmount,
    required double initialBalance,
    required double finalBalance,
    String? note,
    PrintFormat format = PrintFormat.thermal,
  }) async {
    _isGenerating.value = true;

    try {
      // Vérifier le profil d'entreprise
      if (_companyProfile.value == null) {
        await _loadCompanyProfile();
        if (_companyProfile.value == null) {
          SnackbarUtils.showError('company_settings_not_configured'.tr);
          return false;
        }
      }

      // Créer le reçu d'approvisionnement
      final receipt = Receipt.fromDeposit(
        clientId: clientId,
        customer: customer,
        depositAmount: depositAmount,
        initialBalance: initialBalance,
        finalBalance: finalBalance,
        companyInfo: _companyProfile.value!,
        note: note,
        format: format,
      );

      // Générer et afficher le reçu
      _currentReceipt.value = receipt;

      // Définir le format sélectionné
      _selectedFormat.value = format;

      // Imprimer selon le format
      await printReceiptDirect(receipt);

      SnackbarUtils.showSuccess('printing_recu_approvisionnement_genere_avec_succes'.tr);
      return true;
    } catch (e) {
      SnackbarUtils.showError('printing_erreur_lors_generation_recu_2'.trParams({'e': '${e}'}));
      print('❌ Erreur génération reçu d\'approvisionnement: $e');
      return false;
    } finally {
      _isGenerating.value = false;
    }
  }

  /// Génère et imprime un reçu de suivi de compte après utilisation de l'avance
  Future<bool> generateAccountUsageReceipt({
    required int clientId,
    required Customer customer,
    required double usedAmount,
    required double initialBalance,
    required double finalBalance,
    required String saleReference,
    PrintFormat format = PrintFormat.thermal,
  }) async {
    _isGenerating.value = true;

    try {
      // Vérifier le profil d'entreprise
      if (_companyProfile.value == null) {
        await _loadCompanyProfile();
        if (_companyProfile.value == null) {
          SnackbarUtils.showError('company_settings_not_configured'.tr);
          return false;
        }
      }

      // Créer le reçu de suivi de compte
      final receipt = Receipt.fromAccountUsage(
        clientId: clientId,
        customer: customer,
        usedAmount: usedAmount,
        initialBalance: initialBalance,
        finalBalance: finalBalance,
        companyInfo: _companyProfile.value!,
        saleReference: saleReference,
        format: format,
      );

      // Générer et afficher le reçu
      _currentReceipt.value = receipt;

      // Définir le format sélectionné
      _selectedFormat.value = format;

      // Imprimer selon le format
      await printReceiptDirect(receipt);

      SnackbarUtils.showSuccess('printing_recu_suivi_compte_genere_avec_succes'.tr);
      return true;
    } catch (e) {
      SnackbarUtils.showError('printing_erreur_lors_generation_recu_2'.trParams({'e': '${e}'}));
      print('❌ Erreur génération reçu de suivi de compte: $e');
      return false;
    } finally {
      _isGenerating.value = false;
    }
  }

  @override
  void onClose() {
    searchController.dispose();
    saleNumberController.dispose();
    customerNameController.dispose();
    super.onClose();
  }
}
