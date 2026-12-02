import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/api/api_client.dart';
import '../ads/mobile_ads.dart';
import '../config/mobile_config.dart';
import '../contracts/contracts.dart';
import '../customers/customers.dart';
import '../dashboard/dashboard_controller.dart';
import '../dashboard/dashboard_repository.dart';
import '../export/mobile_excel_export.dart';
import '../finance/finance.dart';
import '../navigation/navigation_policy.dart';
import '../notifications/notifications.dart';
import '../profile/profile.dart';
import '../session/session_controller.dart';
import '../suppliers/suppliers.dart';

enum MobileBootstrapState { idle, loading, ready, blocked, error }

final class MobileBootstrapController extends ChangeNotifier {
  MobileBootstrapController(this.client);

  static const customerCreateCapability = 'safecontracts_create_customers';
  static const customerEditCapability = 'safecontracts_edit_customers';
  static const contractCreateCapability = 'safecontracts_create_contracts';
  static const contractEditCapability = 'safecontracts_edit_contracts';
  static const supplierCreateCapability = 'safecontracts_create_suppliers';
  static const supplierEditCapability = 'safecontracts_edit_suppliers';
  static const supplierArchiveCapability = 'safecontracts_archive_suppliers';
  static const viewPayablesCapability = 'safecontracts_view_payables';
  static const viewReceivablesCapability = 'safecontracts_view_receivables';

  final SafeContractsApiClient client;

  MobileBootstrapState state = MobileBootstrapState.idle;
  SessionController? sessionController;
  MobileConfigController? configController;
  DashboardController? dashboardController;
  CustomersController? customersController;
  SuppliersController? suppliersController;
  ContractsController? contractsController;
  FinanceController? financeController;
  NotificationsController? notificationsController;
  ProfileController? profileController;
  MobileExcelExportController? excelExportController;
  MobileNavigationPolicy? navigationPolicy;
  String? message;
  bool usingConfigDefaults = false;
  bool _bootstrapInFlight = false;

  Future<void> bootstrap() async {
    if (_bootstrapInFlight) return;
    _bootstrapInFlight = true;
    try {
      state = MobileBootstrapState.loading;
      message = null;
      usingConfigDefaults = false;
      notifyListeners();

      final nextSessionController = SessionController(client);
      await nextSessionController.bootstrap();
      sessionController = nextSessionController;
      final session = nextSessionController.session;
      if (nextSessionController.state != SessionState.authenticated ||
          session == null) {
        SafeContractsMobileAds.instance.disable();
        message = nextSessionController.errorMessage ??
            'SafeContracts mobile access requires an authorized session.';
        state = nextSessionController.state == SessionState.error
            ? MobileBootstrapState.error
            : MobileBootstrapState.blocked;
        notifyListeners();
        return;
      }

      final nextConfigController = MobileConfigController(
        client,
        onConfigChanged: (next) {
          usingConfigDefaults = false;
          unawaited(SafeContractsMobileAds.instance.configure(next.ads));
          if (state == MobileBootstrapState.ready) notifyListeners();
        },
      );
      await nextConfigController.load();
      configController?.dispose();
      configController = nextConfigController;
      usingConfigDefaults =
          nextConfigController.state == MobileConfigState.error;

      final config = nextConfigController.config;
      final policy = MobileNavigationPolicy.resolve(session, config);
      navigationPolicy = policy;
      final dashboard = DashboardController(
        repository: DashboardRepository(client),
        config: config,
      );
      dashboardController = dashboard;
      final customers = CustomersController(
        repository: CustomersRepository(client),
        pageSize: config.defaultPageSize,
        canAccess: policy.destinations.contains(MobileDestination.customers),
        canCreate: session.can(customerCreateCapability),
        canEdit: session.can(customerEditCapability),
      );
      customersController = customers;
      final suppliers = SuppliersController(
        repository: SuppliersRepository(client),
        canAccess: policy.destinations.contains(MobileDestination.suppliers),
        canCreate: session.can(supplierCreateCapability),
        canEdit: session.can(supplierEditCapability),
        canArchive: session.can(supplierArchiveCapability),
      );
      suppliersController = suppliers;
      final canAccessContracts =
          policy.destinations.contains(MobileDestination.contracts);
      final contracts = ContractsController(
        repository: ContractsRepository(client),
        pageSize: config.defaultPageSize,
        canAccess: canAccessContracts,
        canCreateContract:
            canAccessContracts && session.can(contractCreateCapability),
        canEditContract:
            canAccessContracts && session.can(contractEditCapability),
      );
      contractsController = contracts;
      final finance = FinanceController(
        repository: FinanceRepository(client),
        canViewPayables: session.can(viewPayablesCapability),
        canViewReceivables: session.can(viewReceivablesCapability),
      );
      financeController = finance;
      final notifications = NotificationsController(
        repository: NotificationsRepository(client),
        pageSize: config.defaultPageSize,
        canAccess:
            policy.destinations.contains(MobileDestination.notifications),
      );
      notificationsController = notifications;
      final profile = ProfileController(ProfileRepository(client));
      profileController = profile;
      excelExportController = MobileExcelExportController(
        repository: MobileExcelExportRepository(client),
        filtersProvider: () => dashboard.filters,
        canExport: policy.destinations.contains(MobileDestination.export),
      );

      // Keep initial authenticated boot fast: the dashboard is authoritative for
      // first paint; list/profile/finance controllers load lazily when their
      // destination is opened and retain their existing ensureLoaded guards.
      await dashboard.load();

      state = MobileBootstrapState.ready;
      notifyListeners();
    } on Object {
      // An unexpected downstream bootstrap failure must not strand the UI in
      // loading or make an unrelated ad/configuration exception look like logout.
      SafeContractsMobileAds.instance.disable();
      message = 'Unable to prepare your workspace. Please retry.';
      state = MobileBootstrapState.error;
      notifyListeners();
    } finally {
      _bootstrapInFlight = false;
    }
  }

  void signOutLocalState() {
    SafeContractsMobileAds.instance.disable();
    sessionController?.reset();
    configController?.dispose();
    dashboardController?.dispose();
    customersController?.dispose();
    suppliersController?.dispose();
    contractsController?.dispose();
    financeController?.dispose();
    notificationsController?.dispose();
    profileController?.dispose();
    excelExportController?.dispose();
    configController = null;
    dashboardController = null;
    customersController = null;
    suppliersController = null;
    contractsController = null;
    financeController = null;
    notificationsController = null;
    profileController = null;
    excelExportController = null;
    navigationPolicy = null;
    state = MobileBootstrapState.blocked;
    message = 'Local SafeContracts session state was cleared.';
    notifyListeners();
  }

  @override
  void dispose() {
    SafeContractsMobileAds.instance.disable();
    sessionController?.dispose();
    configController?.dispose();
    dashboardController?.dispose();
    customersController?.dispose();
    suppliersController?.dispose();
    contractsController?.dispose();
    financeController?.dispose();
    notificationsController?.dispose();
    profileController?.dispose();
    excelExportController?.dispose();
    super.dispose();
  }
}
