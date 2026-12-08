import '../../backup/views/backup_page.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../accounts/controllers/account_controller.dart';
import '../../subscription/controllers/subscription_controller.dart';
import '../controllers/dashboard_controller.dart';
import '../widgets/modern_stat_card.dart';
import '../widgets/recent_activities_widget.dart';
import '../widgets/category_sales_pie_chart.dart';
import '../widgets/accounting_summary_widget.dart';
import '../widgets/profitability_stat_card.dart';
import '../../../core/routes/app_routes.dart';
import '../../../core/services/permission_service.dart';
import '../../subscription/widgets/subscription_status_widget.dart';
import '../../decisions/widgets/decisions_alert.dart';
import '../../subscription/views/subscription_status_page.dart';
import '../../cash_registers/widgets/cash_session_indicator.dart';
import '../../boutiques/widgets/boutique_selector_widget.dart';
import '../../boutiques/widgets/boutique_context_indicator.dart';
import '../../boutiques/views/boutiques_management_page.dart';
import '../../sync/widgets/sync_indicator_widget.dart';
import '../../sync/views/cloud_config_page.dart';
import '../../cash_registers/widgets/cash_balance_widget.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../../core/services/auth_service.dart';
import '../../../core/services/api_service.dart';

class ModernDashboardPage extends StatefulWidget {
  const ModernDashboardPage({super.key});

  @override
  State<ModernDashboardPage> createState() => _ModernDashboardPageState();
}

class _ModernDashboardPageState extends State<ModernDashboardPage> {
  late final AuthController authController;
  late final DashboardController dashboardController;

  // Fonctionnalité optionnelle « commerciaux terrain » : le rapport associé
  // ne doit apparaître dans le menu que pour le client qui l'utilise
  // réellement — sinon c'est une entrée vide et déroutante pour tous les
  // autres. L'écran de gestion, lui, reste visible dès que le rôle a la
  // permission (c'est par là qu'on crée le tout premier commercial).
  bool _hasCommerciaux = false;

  @override
  void initState() {
    super.initState();
    authController = Get.find<AuthController>();
    dashboardController = Get.find<DashboardController>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkSubscriptionNotifications();
      // Charger les comptes clients pour le badge dettes dans le drawer
      if (Get.isRegistered<AccountController>()) {
        final accountCtrl = Get.find<AccountController>();
        if (accountCtrl.comptesClients.isEmpty) {
          accountCtrl.loadComptesClients();
        }
      }
      _checkHasCommerciaux();
    });
  }

  Future<void> _checkHasCommerciaux() async {
    try {
      final token = await Get.find<AuthService>().getToken();
      if (token == null) return;
      final response = await http.get(
        Uri.parse('${Get.find<ApiService>().baseUrl}/commerciaux?page=1&limit=1'),
        headers: {'Authorization': 'Bearer $token'},
      );
      if (response.statusCode == 200 && mounted) {
        final data = json.decode(response.body)['data'] as List<dynamic>? ?? [];
        setState(() => _hasCommerciaux = data.isNotEmpty);
      }
    } catch (_) {
      // Non bloquant : l'entrée de menu reste simplement masquée
    }
  }

  Future<void> _checkSubscriptionNotifications() async {
    try {
      final subscriptionController = Get.find<SubscriptionController>();
      if (subscriptionController.shouldShowCriticalNotifications()) {
        await subscriptionController.checkAndShowNotifications(context);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('app_name'.tr),
        backgroundColor: const Color(0xFF1565C0),
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          const BoutiqueContextIndicator(compact: true),
          const SizedBox(width: 8),
          // Bouton de rafraîchissement du dashboard
          Obx(() {
            final isRefreshing =
                dashboardController.isLoadingStats.value || dashboardController.isLoadingSales.value || dashboardController.isLoadingChart.value || dashboardController.isLoadingActivities.value;

            return IconButton(
              icon: isRefreshing
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    )
                  : const Icon(Icons.refresh),
              onPressed: isRefreshing ? null : () => dashboardController.refresh(),
              tooltip: 'dashboard_actualiser_dashboard'.tr,
            );
          }),
          const CashSessionIndicator(),
          const SyncIndicatorWidget(),
          const SubscriptionAppBarWidget(),
          // IconButton(
          //   icon: const Icon(Icons.bug_report),
          //   onPressed: () => Get.to(() => const DebugBoutiqueContextPage()),
          //   tooltip: 'Debug Boutique Context',
          // ),
          // IconButton(
          //   icon: const Icon(Icons.science),
          //   onPressed: () => Get.to(() => const TestBoutiqueInjectionPage()),
          //   tooltip: 'Test Injection BoutiqueId',
          // ),
          // IconButton(
          //   icon: const Icon(Icons.notifications_outlined),
          //   onPressed: () {},
          // ),
          // IconButton(
          //   icon: const Icon(Icons.settings_outlined),
          //   onPressed: () {},
          // ),
        ],
      ),
      drawer: Drawer(
        child: Column(
          children: [
            Container(
              height: 200,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF1565C0), Color(0xFF0D47A1)],
                ),
              ),
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const CircleAvatar(
                        radius: 30,
                        backgroundColor: Colors.white24,
                        child: Icon(Icons.business, size: 30, color: Colors.white),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'LOGESCO v2',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        'dashboard_subtitle'.tr,
                        style: TextStyle(
                          // ignore: deprecated_member_use
                          color: Colors.white.withOpacity(0.8),
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  // Sélecteur de boutique active (visible seulement si multi-boutique)
                  const BoutiqueSelectorWidget(),
                  _buildMenuSection('menu_sales_customers'.tr, [
                    if (_hasPermission('sales', 'READ')) _buildMenuItem(Icons.point_of_sale, 'sales_title'.tr, Colors.green, () => Get.toNamed(AppRoutes.sales)),
                    if (_hasPermission('sales', 'READ')) _buildMenuItem(Icons.description_outlined, 'proforma_title'.tr, Colors.orange, () => Get.toNamed(AppRoutes.proforma)),
                    if (_hasPermission('customers', 'READ')) _buildMenuItem(Icons.people, 'customers_title'.tr, Colors.blue, () => Get.toNamed(AppRoutes.customers)),
                    // if (_hasPermission('sales', 'READ')) _buildMenuItem(Icons.receipt_long, 'receipts_title'.tr, Colors.orange, () {}),
                  ]),
                  _buildMenuSection('menu_stock_products'.tr, [
                    if (_hasPermission('products', 'READ')) _buildMenuItem(Icons.inventory_2, 'products_title'.tr, Colors.purple, () => Get.toNamed(AppRoutes.products)),
                    if (_hasPermission('products', 'READ')) _buildMenuItem(Icons.category, 'categories_title'.tr, Colors.indigo, () => Get.toNamed(AppRoutes.categories)),
                    if (_hasPermission('inventory', 'READ')) _buildMenuItem(Icons.warehouse, 'inventory_stock'.tr, Colors.teal, () => Get.toNamed(AppRoutes.inventory)),
                    if (_hasPermission('stock_inventory', 'READ')) _buildMenuItem(Icons.assignment, 'inventory_title'.tr, Colors.cyan, () => Get.toNamed(AppRoutes.stockInventory)),
                  ]),
                  _buildMenuSection('menu_procurement'.tr, [
                    if (_hasPermission('suppliers', 'READ')) _buildMenuItem(Icons.local_shipping, 'suppliers_title'.tr, Colors.brown, () => Get.toNamed(AppRoutes.suppliers)),
                    if (_hasPermission('procurement', 'READ')) _buildMenuItem(Icons.shopping_cart, 'menu_orders'.tr, Colors.deepOrange, () => Get.toNamed(AppRoutes.procurement)),
                    // if (_hasPermission('procurement', 'READ')) _buildMenuItem(Icons.input, 'menu_receptions'.tr, Colors.green.shade700, () {}),
                  ]),
                  _buildMenuSection('menu_financial'.tr, [
                    if (_hasPermission('accounting', 'READ')) _buildMenuItem(Icons.analytics, 'menu_accounting'.tr, Colors.green, () => Get.toNamed(AppRoutes.accounting)),
                    if (_hasPermission('cash_registers', 'READ')) _buildMenuItem(Icons.account_balance, 'menu_cash_registers'.tr, Colors.amber, () => Get.toNamed(AppRoutes.cashRegisters)),
                    _buildMenuItem(Icons.history, 'menu_cash_sessions'.tr, Colors.blue, () => Get.toNamed(AppRoutes.cashSessionHistory)),
                    if (_hasPermission('accounts', 'READ'))
                      _buildMenuItemWithBadge(
                        Icons.notification_important,
                        'menu_debt_alerts'.tr,
                        Colors.red,
                        () => Get.toNamed(AppRoutes.debtAlerts),
                        _buildDebtBadge(),
                      ),
                  ]),
                  _buildMenuSection('menu_expenses'.tr, [
                    if (_hasPermission('expenses', 'READ')) _buildMenuItem(Icons.category, 'categories_title'.tr, Colors.teal, () => Get.toNamed(AppRoutes.expenseCategories)),
                    if (_hasPermission('financial_movements', 'READ')) _buildMenuItem(Icons.account_balance_wallet, 'menu_movements'.tr, Colors.pink, () => Get.toNamed(AppRoutes.financialMovements)),
                  ]),
                  _buildMenuSection('menu_reports'.tr, [
                    if (_hasPermission('reports', 'READ')) _buildMenuItem(Icons.assessment, 'menu_balance_sheet'.tr, Colors.green, () => Get.toNamed(AppRoutes.activityReport)),
                    if (_hasPermission('reports', 'READ')) _buildMenuItem(Icons.discount, 'menu_discount_reports'.tr, Colors.deepOrange, () => Get.toNamed(AppRoutes.discountReports)),
                    if (_hasPermission('reports', 'READ')) _buildMenuItem(Icons.bar_chart, 'menu_product_analytics'.tr, Colors.blue, () => Get.toNamed(AppRoutes.productAnalytics)),
                    // Fonctionnalité optionnelle : n'apparaît que si des commerciaux existent (voir _checkHasCommerciaux)
                    if (_hasPermission('reports', 'READ') && _hasCommerciaux)
                      _buildMenuItem(Icons.badge_outlined, 'commercials_ventes_par_commercial'.tr, Colors.brown, () => Get.toNamed(AppRoutes.commercialReport)),
                  ]),
                  _buildMenuSection('menu_administration'.tr, [
                    if (_hasPermission('users', 'READ')) _buildMenuItem(Icons.people_outline, 'users_title'.tr, Colors.grey, () => Get.toNamed(AppRoutes.users)),
                    if (_hasPermission('users', 'ROLES')) _buildMenuItem(Icons.admin_panel_settings, 'roles_title'.tr, Colors.indigo, () => Get.toNamed(AppRoutes.roles)),
                    if (_hasPermission('company_settings', 'READ')) _buildMenuItem(Icons.business, 'menu_company'.tr, Colors.blueGrey, () => Get.toNamed(AppRoutes.companySettings)),
                    if (_hasPermission('users', 'READ')) _buildMenuItem(Icons.store, 'menu_shops'.tr, Colors.teal, () => Get.to(() => const BoutiquesManagementPage())),
                    if (_hasPermission('commercials', 'READ')) _buildMenuItem(Icons.badge_outlined, 'menu_commercials'.tr, Colors.brown, () => Get.toNamed(AppRoutes.commercials)),
                    if (_hasPermission('users', 'READ')) _buildMenuItem(Icons.dashboard_customize, 'boutiques_dashboard_consolide'.tr, Colors.deepPurple, () => Get.toNamed(AppRoutes.boutiqueDashboard)),
                    // if (_hasPermission('printing', 'READ')) _buildMenuItem(Icons.print, 'menu_printing'.tr, Colors.deepPurple, () => Get.toNamed(AppRoutes.printing)),
                    // Connexion au cloud (lien Neon) : administrateur, sur le poste qui héberge le serveur. Visible aussi pour un
                    // client 100 % local : c'est ce qui lui permet d'activer le cloud sans modifier le .env à la main.
                    if (CloudConfigPage.disponible)
                      _buildMenuItem(Icons.cloud_sync_outlined, 'plain_cloud_connection_neon'.tr, Colors.cyan, () => Get.to(() => const CloudConfigPage())),
                    // Sauvegardes de la base de données : administrateur, sur le poste qui héberge le serveur
                    if (BackupPage.disponible)
                      _buildMenuItem(Icons.backup_outlined, 'menu_backup'.tr, Colors.lightGreen, () => Get.to(() => const BackupPage())),
                    _buildMenuItem(Icons.card_membership, 'menu_subscription'.tr, Colors.deepOrange, () {
                      Get.to(() => const SubscriptionStatusPage());
                    }),
                  ]),
                  // Menu synchronisation cloud (Type 3 uniquement — s'auto-masque si non applicable)
                  const SyncDrawerMenuItem(),
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.logout, color: Colors.red),
                    title: Text('auth_logout_button'.tr),
                    onTap: () => _showLogoutDialog(context),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.grey.shade50,
              Colors.white,
            ],
          ),
        ),
        child: RefreshIndicator(
          onRefresh: dashboardController.refresh,
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: MediaQuery.of(context).size.width < 600 ? 12 : 20,
              vertical: 16,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Bannière de notification d'abonnement
                const SubscriptionNotificationBanner(),

                // En-tête moderne avec informations utilisateur
                _buildModernHeader(authController),

                const SizedBox(height: 24),

                // Statut d'abonnement
                const SubscriptionStatusWidget(showDetails: false),

                const SizedBox(height: 16),

                // Décisions à prendre sur le stock (invisible s'il n'y en a pas)
                const DecisionsAlert(margin: EdgeInsets.only(bottom: 16)),

                // Solde de la caisse courante
                // const CashBalanceWidget(),

                const SizedBox(height: 16),

                // Actions rapides
                _buildQuickActions(),

                const SizedBox(height: 24),

                // Vue d'ensemble (statistiques principales)
                _buildMainStats(dashboardController),

                const SizedBox(height: 24),

                // Statistiques détaillées des ventes
                _buildSalesStats(dashboardController),

                const SizedBox(height: 24),

                // Résumé comptable
                const AccountingSummaryWidget(),

                const SizedBox(height: 24),

                // Graphique camembert et activités récentes
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isMobile = constraints.maxWidth < 700;
                    if (isMobile) {
                      return Column(
                        children: [
                          Obx(() => CategorySalesPieChart(
                                categoryData: dashboardController.categorySalesData.toList(),
                                isLoading: dashboardController.isLoadingCategories.value,
                              )),
                          const SizedBox(height: 20),
                          Obx(() => RecentActivitiesWidget(
                                activities: dashboardController.recentActivities.toList(),
                                isLoading: dashboardController.isLoadingActivities.value,
                              )),
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 3,
                          child: Obx(() => CategorySalesPieChart(
                                categoryData: dashboardController.categorySalesData.toList(),
                                isLoading: dashboardController.isLoadingCategories.value,
                              )),
                        ),
                        const SizedBox(width: 20),
                        Expanded(
                          flex: 2,
                          child: Obx(() => RecentActivitiesWidget(
                                activities: dashboardController.recentActivities.toList(),
                                isLoading: dashboardController.isLoadingActivities.value,
                              )),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Get.toNamed(AppRoutes.createSale),
        icon: const Icon(
          Icons.add,
          color: Colors.white,
        ),
        label: Text(
          'dashboard_new_sale'.tr,
          style: TextStyle(color: Colors.white),
        ),
        backgroundColor: const Color(0xFF4CAF50),
        elevation: 8,
      ),
    );
  }

  Widget _buildMenuSection(String title, List<Widget> items) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: Colors.grey[600],
              letterSpacing: 1.2,
            ),
          ),
        ),
        ...items,
      ],
    );
  }

  Widget _buildMenuItem(IconData icon, String title, Color color, VoidCallback onTap) {
    return ListTile(
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, color: color, size: 20),
      ),
      title: Text(
        title,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      ),
      onTap: onTap,
      dense: true,
    );
  }

  Widget _buildMenuItemWithBadge(IconData icon, String title, Color color, VoidCallback onTap, Widget badge) {
    return ListTile(
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, color: color, size: 20),
      ),
      title: Text(
        title,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      ),
      trailing: badge,
      onTap: onTap,
      dense: true,
    );
  }

  Widget _buildQuickAccessCard(IconData icon, String title, Color color, VoidCallback onTap) {
    return Container(
      width: 120,
      margin: const EdgeInsets.only(right: 12),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        elevation: 2,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, color: color, size: 24),
                ),
                const SizedBox(height: 8),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey[700],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCompactStatCard(String title, String value, String subtitle, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.grey.withOpacity(0.1),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.grey[600],
                  fontWeight: FontWeight.w500,
                ),
              ),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: color.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Icon(icon, color: color, size: 16),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: Colors.grey[800],
            ),
          ),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 11,
              color: Colors.grey[500],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModernHeader(AuthController authController) {
    return Obx(() {
      final user = authController.currentUser.value;
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFF1565C0), Color(0xFF0D47A1)]),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [BoxShadow(color: Colors.blue.withOpacity(0.3), blurRadius: 15, offset: const Offset(0, 8))],
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isMobile = constraints.maxWidth < 500;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isMobile) ...[
                  Text('dashboard_title'.tr, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.white)),
                  const SizedBox(height: 4),
                  Text('dashboard_welcome'.tr + ', ${user?.nomUtilisateur ?? 'Utilisateur'} !', style: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.9))),
                  const SizedBox(height: 12),
                  SizedBox(width: double.infinity, child: _buildHeaderButton('+ ${'dashboard_new_sale'.tr}', Colors.green, () => Get.toNamed(AppRoutes.createSale))),
                ] else ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('dashboard_title'.tr, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: Colors.white)),
                            const SizedBox(height: 4),
                            Text('dashboard_welcome_message'.tr, style: TextStyle(fontSize: 14, color: Colors.white.withOpacity(0.8))),
                          ],
                        ),
                      ),
                      _buildHeaderButton('+ ${'dashboard_new_sale'.tr}', Colors.green, () => Get.toNamed(AppRoutes.createSale)),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Text('dashboard_welcome'.tr + ', ${user?.nomUtilisateur ?? 'Utilisateur'} !', style: TextStyle(fontSize: 16, color: Colors.white.withOpacity(0.9))),
                ],
              ],
            );
          },
        ),
      );
    });
  }

  Widget _buildHeaderButton(String text, Color color, VoidCallback onPressed, {Color? textColor}) {
    return ElevatedButton(
      onPressed: onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: color,
        foregroundColor: textColor ?? Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(25),
        ),
        elevation: 0,
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildQuickActions() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'dashboard_quick_actions'.tr,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: Color(0xFF1565C0),
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 100,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              if (_hasPermission('sales', 'CREATE'))
                _buildQuickActionCard(
                  Icons.point_of_sale,
                  'sales_new'.tr,
                  Colors.green,
                  () => Get.toNamed(AppRoutes.createSale),
                ),
              if (_hasPermission('sales', 'CREATE'))
                _buildQuickActionCard(
                  Icons.description_outlined,
                  'proforma_new'.tr,
                  Colors.cyan,
                  () => Get.toNamed(AppRoutes.proforma),
                ),
              if (_hasPermission('financial_movements', 'CREATE'))
                _buildQuickActionCard(
                  Icons.account_balance_wallet,
                  'dashboard_financial_movement'.tr,
                  Colors.pink,
                  () => Get.toNamed(AppRoutes.createFinancialMovement),
                ),
              if (_hasPermission('productS', 'CREATE'))
                _buildQuickActionCard(
                  Icons.add_box,
                  'dashboard_new_product'.tr,
                  Colors.blue,
                  () => Get.toNamed(AppRoutes.createProduct),
                ),
              if (_hasPermission('customerS', 'CREATE'))
                _buildQuickActionCard(
                  Icons.person_add,
                  'dashboard_new_customer'.tr,
                  Colors.orange,
                  () => Get.toNamed(AppRoutes.createCustomer),
                ),
              if (_hasPermission('procurement', 'CREATE'))
                _buildQuickActionCard(
                  Icons.shopping_cart,
                  'dashboard_new_order'.tr,
                  Colors.purple,
                  () => Get.toNamed(AppRoutes.createProcurement),
                ),
              if (_hasPermission('accounting', 'READ'))
                _buildQuickActionCard(
                  Icons.analytics,
                  'dashboard_accounting'.tr,
                  Colors.green,
                  () => Get.toNamed(AppRoutes.accounting),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildQuickActionCard(IconData icon, String title, Color color, VoidCallback onTap) {
    return Container(
      width: 140,
      margin: const EdgeInsets.only(right: 16),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        elevation: 3,
        shadowColor: Colors.black.withOpacity(0.1),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, color: color, size: 24),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey[700],
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMainStats(DashboardController controller) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'dashboard_overview'.tr,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: Color(0xFF1565C0),
          ),
        ),
        const SizedBox(height: 16),
        Obx(() {
          final stats = controller.generalStats;
          final isLoading = controller.isLoadingStats.value;

          return LayoutBuilder(
            builder: (context, constraints) {
              final isMobile = constraints.maxWidth < 600;
              final crossAxisCount = isMobile ? 2 : 4;
              final mainAxisExtent = isMobile ? 150.0 : 160.0;
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: crossAxisCount,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  mainAxisExtent: mainAxisExtent,
                ),
                itemCount: 4,
                itemBuilder: (context, index) {
                  final items = [
                    ModernStatCard(
                      title: 'dashboard_total_products'.tr,
                      value: '${stats['totalProducts'] ?? 0}',
                      subtitle: 'dashboard_in_stock'.tr,
                      icon: Icons.inventory_2,
                      color: const Color(0xFF4CAF50),
                      isLoading: isLoading,
                      onTap: () => Get.toNamed(AppRoutes.products),
                      trailing: const TrendIndicator(percentage: 12.5, isPositive: true),
                    ),
                    ModernStatCard(
                      title: 'dashboard_completed_sales'.tr,
                      value: '${stats['totalSales'] ?? 0}',
                      subtitle: 'dashboard_this_month'.tr,
                      icon: Icons.trending_up,
                      color: const Color(0xFF2196F3),
                      isLoading: isLoading,
                      onTap: () => Get.toNamed(AppRoutes.sales),
                    ),
                    ModernStatCard(
                      title: 'dashboard_pending_sales'.tr,
                      value: '${stats['pendingOrders'] ?? 0}',
                      subtitle: 'dashboard_to_process'.tr,
                      icon: Icons.pending_actions,
                      color: const Color(0xFFFF9800),
                      isLoading: isLoading,
                    ),
                    const ProfitabilityStatCard(),
                  ];
                  return items[index];
                },
              );
            },
          );
        }),
      ],
    );
  }

  Widget _buildSalesStats(DashboardController controller) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'dashboard_sales_stats'.tr,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: Color(0xFF1565C0),
          ),
        ),
        const SizedBox(height: 16),
        Obx(() {
          final stats = controller.salesStats;
          final isLoading = controller.isLoadingSales.value;

          return LayoutBuilder(
            builder: (context, constraints) {
              final isMobile = constraints.maxWidth < 600;
              if (isMobile) {
                return Column(
                  children: [
                    ModernStatCard(
                        title: 'dashboard_today_sales_count'.tr,
                        value: '${stats['todaySales'] ?? 0}',
                        subtitle: '${(stats['todayRevenue'] as num? ?? 0).toDouble().toStringAsFixed(2)} FCFA',
                        icon: Icons.today,
                        color: const Color(0xFF4CAF50),
                        isLoading: isLoading),
                    const SizedBox(height: 12),
                    ModernStatCard(
                        title: 'dashboard_week_sales'.tr,
                        value: '${stats['weekSales'] ?? 0}',
                        subtitle: '${(stats['weekRevenue'] as num? ?? 0).toDouble().toStringAsFixed(2)} FCFA',
                        icon: Icons.date_range,
                        color: const Color(0xFF2196F3),
                        isLoading: isLoading),
                    const SizedBox(height: 12),
                    ModernStatCard(
                        title: 'dashboard_month_sales'.tr,
                        value: '${stats['monthSales'] ?? 0}',
                        subtitle: '${(stats['monthRevenue'] as num? ?? 0).toDouble().toStringAsFixed(2)} FCFA',
                        icon: Icons.calendar_month,
                        color: const Color(0xFFFF9800),
                        isLoading: isLoading),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(
                      child: ModernStatCard(
                          title: 'dashboard_today_sales_count'.tr,
                          value: '${stats['todaySales'] ?? 0}',
                          subtitle: '${(stats['todayRevenue'] as num? ?? 0).toDouble().toStringAsFixed(2)} FCFA',
                          icon: Icons.today,
                          color: const Color(0xFF4CAF50),
                          isLoading: isLoading)),
                  const SizedBox(width: 16),
                  Expanded(
                      child: ModernStatCard(
                          title: 'dashboard_week_sales'.tr,
                          value: '${stats['weekSales'] ?? 0}',
                          subtitle: '${(stats['weekRevenue'] as num? ?? 0).toDouble().toStringAsFixed(2)} FCFA',
                          icon: Icons.date_range,
                          color: const Color(0xFF2196F3),
                          isLoading: isLoading)),
                  const SizedBox(width: 16),
                  Expanded(
                      child: ModernStatCard(
                          title: 'dashboard_month_sales'.tr,
                          value: '${stats['monthSales'] ?? 0}',
                          subtitle: '${(stats['monthRevenue'] as num? ?? 0).toDouble().toStringAsFixed(2)} FCFA',
                          icon: Icons.calendar_month,
                          color: const Color(0xFFFF9800),
                          isLoading: isLoading)),
                ],
              );
            },
          );
        }),
      ],
    );
  }

  void _showLogoutDialog(BuildContext context) {
    final AuthController authController = Get.find<AuthController>();

    Get.dialog(
      AlertDialog(
        title: Text('auth_logout_button'.tr),
        content: Text('auth_logout_confirm'.tr),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('cancel'.tr),
          ),
          ElevatedButton(
            onPressed: () async {
              Get.back(); // Fermer le dialog via GetX
              await authController.logout();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: Text('auth_logout_button'.tr),
          ),
        ],
      ),
    );
  }

  /// Vérifie si l'utilisateur a une permission spécifique
  bool _hasPermission(String module, String privilege) {
    try {
      final permissionService = Get.find<PermissionService>();
      return permissionService.hasPermission(module, privilege);
    } catch (e) {
      print('⚠️ PermissionService non disponible pour $module.$privilege');
      return false;
    }
  }

  /// Badge affichant le nombre de clients avec une dette non réglée
  Widget _buildDebtBadge() {
    try {
      final accountCtrl = Get.find<AccountController>();
      return Obx(() {
        final count = accountCtrl.comptesClients.where((c) => c.soldeActuel < 0).length; // dette = solde négatif (une avance, solde positif, n'est pas une dette)
        if (count == 0) return const SizedBox.shrink();
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: Colors.red,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            '$count',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        );
      });
    } catch (_) {
      return const SizedBox.shrink();
    }
  }
}
