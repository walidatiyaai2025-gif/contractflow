import 'dart:async';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:flutter/material.dart';

import '../../core/branding/safe_contracts_brand.dart';
import '../../core/localization/safecontracts_localizations.dart';
import '../ads/mobile_ads.dart';
import '../ads/alkenzy_rewarded_fun_service.dart';
import '../ads/alkenzy_rewarded_fun.dart';
import '../ads/alkenzy_ad_placements.dart';
import '../collections/collections.dart';
import '../collections/collections_screen.dart';
import '../config/mobile_config.dart';
import '../contracts/contract_details_screen.dart';
import '../contracts/contract_edit_screen.dart';
import '../contracts/contracts.dart';
import '../contracts/contracts_activation.dart';
import '../contracts/contracts_screen.dart';
import '../contracts/premium_contract_details_screen.dart';
import '../customers/customers.dart';
import '../customers/customers_screen.dart';
import '../dashboard/dashboard_context_screen.dart';
import '../dashboard/dashboard_controller.dart';
import '../dashboard/dashboard_models.dart';
import '../dashboard/dashboard_two_screen.dart';
import '../export/mobile_excel_export.dart';
import '../export/mobile_excel_export_screen.dart';
import '../finance/finance.dart';
import '../finance/finance_screen.dart';
import '../followups/followups.dart';
import '../followups/followups_screen.dart';
import '../notifications/deep_link.dart';
import '../notifications/notifications.dart';
import '../notifications/notifications_screen.dart';
import '../notifications/push_registration.dart';
import '../payments/payments.dart';
import '../payments/payments_screen.dart';
import '../profile/profile.dart';
import '../profile/profile_screen.dart';
import '../records/mobile_quick_add_screen.dart';
import '../refresh/silent_refresh.dart';
import '../session/session_controller.dart';
import '../suppliers/suppliers.dart';
import '../suppliers/suppliers_screen.dart';
import '../ui/safecontracts_design.dart';
import 'navigation_policy.dart';
import 'auto_tour_mode.dart';

final class SafeContractsShell extends StatefulWidget {
  const SafeContractsShell({
    required this.session,
    required this.config,
    required this.policy,
    required this.dashboardController,
    required this.customersController,
    required this.suppliersController,
    required this.contractsController,
    required this.financeController,
    required this.notificationsController,
    required this.profileController,
    required this.excelExportController,
    required this.pushRegistration,
    required this.languageCode,
    required this.onLanguageChanged,
    required this.usingConfigDefaults,
    required this.onClearSession,
    super.key,
  });

  final SafeContractsSession session;
  final SafeContractsMobileConfig config;
  final MobileNavigationPolicy policy;
  final DashboardController dashboardController;
  final CustomersController customersController;
  final SuppliersController suppliersController;
  final ContractsController contractsController;
  final FinanceController financeController;
  final NotificationsController notificationsController;
  final ProfileController profileController;
  final MobileExcelExportController excelExportController;
  final MobilePushRegistration pushRegistration;
  final String languageCode;
  final ValueChanged<String> onLanguageChanged;
  final bool usingConfigDefaults;
  final VoidCallback onClearSession;

  @override
  State<SafeContractsShell> createState() => _SafeContractsShellState();
}

final class _SafeContractsShellState extends State<SafeContractsShell>
    with WidgetsBindingObserver {
  static const Duration _liveRefreshInterval = Duration(seconds: 12);
  static const String _autoTourPreferenceKey = 'alkenzy_auto_tour_v1';

  MobileDestination _selected = MobileDestination.dashboard;
  Timer? _liveRefreshTimer;
  bool _liveRefreshInFlight = false;
  bool _foreground = true;
  int _liveRefreshRevision = 0;
  DateTime? _backgroundAt;
  bool _adNavigationInFlight = false;
  final FlutterSecureStorage _autoTourStorage = const FlutterSecureStorage();
  final Random _autoTourRandom = Random();
  bool _autoTourEnabled = false; // Opt-in only; never default-on for AdMob.
  Timer? _autoTourTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_restoreAutoTourPreference());
    _liveRefreshTimer = Timer.periodic(
      _liveRefreshInterval,
      (_) => unawaited(_refreshActiveSurface()),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_refreshActiveSurface());
      unawaited(AlkenzyFullScreenAds.instance.prepare());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _backgroundAt = DateTime.now();
    }
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _autoTourTimer?.cancel();
    if (_foreground) {
      _scheduleAutoTour(); // Foreground interval starts anew after resume.
      final backgroundAt = _backgroundAt;
      _backgroundAt = null;
      // App-open is permitted only on a genuine return from background.
      // Never show during login, first app launch, edit forms or over dialogs.
      if (backgroundAt != null &&
          DateTime.now().difference(backgroundAt) >=
              const Duration(minutes: 2) &&
          (_selected == MobileDestination.dashboard ||
              _selected == MobileDestination.dashboardTwo) &&
          !AlkenzyRewardedFun.instance.busy &&
          !AlkenzyFullScreenAds.instance.isShowing &&
          ModalRoute.of(context)?.isCurrent == true) {
        unawaited(AlkenzyFullScreenAds.instance.showAppOpenOnForeground());
      }
      unawaited(_refreshActiveSurface());
    }
  }

  @override
  void dispose() {
    _liveRefreshTimer?.cancel();
    _autoTourTimer?.cancel();
    SafeContractsMobileAds.instance.setAutoTourMode(false);
    WidgetsBinding.instance.removeObserver(this);
    AlkenzyFullScreenAds.instance.reset();
    super.dispose();
  }


  Future<void> _restoreAutoTourPreference() async {
    try {
      final saved = await _autoTourStorage.read(key: _autoTourPreferenceKey);
      if (mounted && saved == 'true') _setAutoTour(true, persist: false);
    } on Object {
      // Secure storage can be temporarily unavailable; default stays OFF.
    }
  }

  void _setAutoTour(bool enabled, {bool persist = true}) {
    if (!mounted || enabled == _autoTourEnabled) return;
    setState(() => _autoTourEnabled = enabled);
    // Suppress all app-owned and legacy ad placements during automated
    // navigation. Automatic tabs must never generate monetized impressions.
    SafeContractsMobileAds.instance.setAutoTourMode(enabled);
    _scheduleAutoTour();
    if (persist) {
      unawaited(_persistAutoTour(enabled));
    }
  }

  Future<void> _persistAutoTour(bool enabled) async {
    try {
      await _autoTourStorage.write(
        key: _autoTourPreferenceKey,
        value: enabled ? 'true' : 'false',
      );
    } on Object {
      // UI remains usable if local secure storage is unavailable.
    }
  }

  void _scheduleAutoTour() {
    _autoTourTimer?.cancel();
    _autoTourTimer = null;
    if (!_autoTourEnabled || !_foreground || !mounted) return;
    _autoTourTimer = Timer.periodic(
      AlkenzyAutoTourMode.interval,
      (_) => _advanceAutoTour(),
    );
  }

  void _advanceAutoTour() {
    if (!_autoTourEnabled || !_foreground || !mounted ||
        _adNavigationInFlight || _liveRefreshInFlight ||
        AlkenzyFullScreenAds.instance.isShowing ||
        AlkenzyRewardedFun.instance.busy ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final next = AlkenzyAutoTourMode.next(
      current: _selected,
      destinations: widget.policy.destinations,
      randomIndex: _autoTourRandom.nextInt(1 << 30),
    );
    if (next == null || next == _selected) return;
    // Never call _selectDestination: that records user navigation for
    // full-screen AdMob and can create invalid automated ad traffic.
    setState(() => _selected = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _autoTourEnabled) unawaited(_refreshActiveSurface());
    });
  }

  Future<void> _refreshActiveSurface() async {
    if (!mounted || !_foreground || _liveRefreshInFlight) return;
    _liveRefreshInFlight = true;
    var shellSnapshotChanged = false;
    try {
      switch (_selected) {
        case MobileDestination.dashboard:
        case MobileDestination.dashboardTwo:
          await widget.dashboardController.refreshSilently();
          shellSnapshotChanged = true;
          break;
        case MobileDestination.customers:
          await widget.customersController.refreshSilently();
          shellSnapshotChanged = true;
          break;
        case MobileDestination.suppliers:
          await widget.suppliersController.refreshSilently();
          shellSnapshotChanged = true;
          break;
        case MobileDestination.contracts:
          await widget.contractsController.activateForVisibleTab();
          shellSnapshotChanged = true;
          break;
        case MobileDestination.finance:
          await widget.financeController.refreshSilently();
          shellSnapshotChanged = true;
          break;
        case MobileDestination.notifications:
          await widget.notificationsController.refreshSilently();
          shellSnapshotChanged = true;
          break;
        case MobileDestination.profile:
          await widget.profileController.refreshSilently();
          shellSnapshotChanged = true;
          break;
        case MobileDestination.payments:
        case MobileDestination.collections:
        case MobileDestination.followUps:
          if (mounted) {
            setState(() => _liveRefreshRevision++);
          }
          break;
        case MobileDestination.export:
          await widget.dashboardController.refreshSilently();
          shellSnapshotChanged = true;
          break;
      }
      if (shellSnapshotChanged && mounted) {
        setState(() {});
      }
    } on Object {
      // Automatic refresh is deliberately non-disruptive for populated screens.
      // Empty/error Contracts snapshots use activateForVisibleTab(), which
      // exposes a real load error instead of presenting a false empty state.
    } finally {
      _liveRefreshInFlight = false;
    }
  }

  void _selectDestination(MobileDestination destination) {
    if (_adNavigationInFlight) return;
    if (_autoTourEnabled) _setAutoTour(false); // User takes control.
    if (_selected != destination) {
      final previous = _selected;
      AlkenzyFullScreenAds.instance.recordNavigation();
      // Only before leaving a completed reading/report surface.
      if (destination == MobileDestination.dashboard &&
          (previous == MobileDestination.contracts ||
              previous == MobileDestination.export)) {
        unawaited(
          _navigateAtNaturalBreak(
            destination,
            reports: previous == MobileDestination.export,
          ),
        );
        return;
      }
      setState(() => _selected = destination);
    }
    unawaited(_refreshActiveSurface());
  }

  Future<void> _navigateAtNaturalBreak(
    MobileDestination destination, {
    required bool reports,
  }) async {
    _adNavigationInFlight = true;
    try {
      await AlkenzyFullScreenAds.instance.maybeShowAtNaturalBreak(
        reports: reports,
      );
    } finally {
      _adNavigationInFlight = false;
      if (mounted) {
        setState(() => _selected = destination);
        unawaited(_refreshActiveSurface());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.scL10n;
    if (!widget.policy.destinations.contains(_selected)) {
      _selected = widget.policy.destinations.first;
    }

    final bottomDestinations = _bottomDestinations();
    final quickAdds = availableMobileQuickAdds(widget.session);
    return Scaffold(
      backgroundColor: SafeContractsVisual.background,
      appBar: AppBar(
        backgroundColor: SafeContractsVisual.navy,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 8,
        flexibleSpace: const DecoratedBox(
          decoration: BoxDecoration(
            gradient: SafeContractsVisual.premiumHeaderGradient,
          ),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(11),
              ),
              child: const SafeContractsBrandMark(size: 32, borderRadius: 9),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(
                        text: SafeContractsBrand.name,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      TextSpan(
                        text: '  •  ${_label(l10n, _selected)}',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.76),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                ),
              ),
            ),
          ],
        ),
      ),
      drawer: NavigationDrawer(
        backgroundColor: SafeContractsVisual.navyDeep,
        indicatorColor: Colors.white.withValues(alpha: 0.14),
        selectedIndex: widget.policy.destinations.indexOf(_selected),
        onDestinationSelected: (index) {
          final destination = widget.policy.destinations[index];
          _selectDestination(destination);
          Navigator.of(context).pop();
        },
        children: [
          Container(
            margin: const EdgeInsets.fromLTRB(12, 14, 12, 10),
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
            decoration: BoxDecoration(
              gradient: SafeContractsVisual.premiumHeaderGradient,
              borderRadius: BorderRadius.circular(SafeContractsVisual.radius),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x2B092944),
                  blurRadius: 20,
                  offset: Offset(0, 8),
                ),
              ],
            ),
            child: Row(
              children: [
                const SafeContractsBrandMark(size: 48, borderRadius: 13),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        SafeContractsBrand.name,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.isArabic
                            ? 'مساحة العمل التنفيذية'
                            : 'Executive workspace',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Colors.white.withValues(alpha: 0.70),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          ...widget.policy.destinations.map(
            (destination) => NavigationDrawerDestination(
              icon: Icon(
                _icon(destination),
                color: Colors.white.withValues(alpha: 0.84),
              ),
              selectedIcon: Icon(_icon(destination), color: Colors.white),
              label: Text(
                _label(l10n, destination),
                style: TextStyle(
                  color: Colors.white.withValues(
                    alpha: destination == _selected ? 1.0 : 0.84,
                  ),
                  fontWeight: destination == _selected
                      ? FontWeight.w800
                      : FontWeight.w600,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: AlkenzyRewardedFunButton(languageCode: widget.languageCode),
          ),
        ],
      ),
      body: Listener(
        onPointerDown: (_) {
          // A real user gesture ends the opt-in presentation immediately.
          if (_autoTourEnabled) _setAutoTour(false);
        },
        child: SafeContractsBackdrop(
        child: Column(
          children: [
            if (widget.usingConfigDefaults)
              MaterialBanner(
                backgroundColor: SafeContractsVisual.amberSoft,
                content: Text(
                  l10n.t(
                    'Remote mobile configuration is unavailable. Safe defaults are active.',
                  ),
                ),
                actions: const <Widget>[SizedBox.shrink()],
              ),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                reverseDuration: const Duration(milliseconds: 190),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) {
                  final slide = Tween<Offset>(
                    begin: const Offset(0.025, 0),
                    end: Offset.zero,
                  ).animate(animation);
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(position: slide, child: child),
                  );
                },
                child: KeyedSubtree(
                  key: ValueKey<MobileDestination>(_selected),
                  child: _body(),
                ),
              ),
            ),
          ],
        ),
        ),
      ),
      floatingActionButton: quickAdds.isEmpty
          ? null
          : _QuickAddFab(
              tooltip: l10n.isArabic ? 'إضافة جديدة' : 'Quick add',
              onPressed: () => unawaited(_showQuickAdd(quickAdds)),
            ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      bottomNavigationBar: bottomDestinations.isEmpty
          ? null
          : SafeContractsAdsAboveFooter(
              // Keep only one visible banner on each phone-sized screen.
              showBanner: !{
                MobileDestination.dashboard,
                MobileDestination.dashboardTwo,
                MobileDestination.contracts,
                MobileDestination.customers,
                MobileDestination.suppliers,
              }.contains(_selected),
              footer: _SafeContractsBottomNavigation(
                destinations: bottomDestinations,
                selected: _selected,
                labelFor: (destination) => _label(l10n, destination),
                onSelected: _selectDestination,
              ),
            ),
    );
  }

  List<MobileDestination> _bottomDestinations() {
    const preferred = <MobileDestination>[
      MobileDestination.dashboard,
      MobileDestination.customers,
      MobileDestination.contracts,
      MobileDestination.payments,
      MobileDestination.profile,
    ];
    return preferred
        .where(widget.policy.destinations.contains)
        .take(5)
        .toList(growable: false);
  }

  Widget _body() {
    final apiClient = widget.contractsController.repository.client;
    return switch (_selected) {
      MobileDestination.dashboard => DashboardContextScreen(
        controller: widget.dashboardController,
        currency: widget.config.currency,
        onOpenPayments:
            widget.policy.destinations.contains(MobileDestination.payments)
            ? () => _selectDestination(MobileDestination.payments)
            : null,
      ),
      MobileDestination.dashboardTwo => DashboardTwoScreen(
        controller: widget.dashboardController,
        currency: widget.config.currency,
        onOpenPayments:
            widget.policy.destinations.contains(MobileDestination.payments)
            ? () => _selectDestination(MobileDestination.payments)
            : null,
        onOpenContract: _openContract,
      ),
      MobileDestination.customers => CustomersScreen(
        controller: widget.customersController,
      ),
      MobileDestination.suppliers => SuppliersScreen(
        controller: widget.suppliersController,
      ),
      MobileDestination.contracts => ContractsScreen(
        controller: widget.contractsController,
        customers:
            widget.dashboardController.overview?.customers ??
            const <CustomerOption>[],
        currency: widget.config.currency,
        onOpenContract: _openContract,
      ),
      MobileDestination.payments => PaymentsScreen(
        repository: PaymentsRepository(apiClient),
        pageSize: widget.config.defaultPageSize,
        filters: widget.dashboardController.filters,
        currency: widget.config.currency,
        canManagePayments: widget.session.can('safecontracts_manage_payments'),
        canEnterCollection: widget.policy.canEnterCollection,
        onDataChanged: () =>
            unawaited(widget.dashboardController.refreshSilently()),
        refreshRevision: _liveRefreshRevision,
      ),
      MobileDestination.collections => CollectionsScreen(
        repository: CollectionsRepository(apiClient),
        pageSize: widget.config.defaultPageSize,
        filters: widget.dashboardController.filters,
        refreshRevision: _liveRefreshRevision,
      ),
      MobileDestination.finance => FinanceScreen(
        controller: widget.financeController,
      ),
      MobileDestination.followUps => FollowUpsScreen(
        repository: FollowUpsRepository(apiClient),
        pageSize: widget.config.defaultPageSize,
        filters: widget.dashboardController.filters,
        currency: widget.config.currency,
        canManage: widget.policy.canManageFollowUps,
        refreshRevision: _liveRefreshRevision,
      ),
      MobileDestination.notifications => NotificationsScreen(
        controller: widget.notificationsController,
        onOpenDeepLink: _openDeepLink,
      ),
      MobileDestination.export => MobileExcelExportScreen(
        controller: widget.excelExportController,
      ),
      MobileDestination.profile => ProfileScreen(
        session: widget.session,
        config: widget.config,
        controller: widget.profileController,
        pushRegistration: widget.pushRegistration,
        languageCode: widget.languageCode,
        onLanguageChanged: widget.onLanguageChanged,
        onClearSession: widget.onClearSession,
        autoTourEnabled: _autoTourEnabled,
        onAutoTourChanged: _setAutoTour,
      ),
    };
  }

  Future<void> _showQuickAdd(List<MobileQuickAddType> actions) async {
    final selected = await showModalBottomSheet<MobileQuickAddType>(
      context: context,
      backgroundColor: SafeContractsVisual.surface,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) => _QuickAddSheet(actions: actions),
    );
    if (!mounted || selected == null) return;

    final created = await Navigator.of(context).push<bool>(
      PageRouteBuilder<bool>(
        pageBuilder: (context, animation, secondaryAnimation) {
          return MobileQuickAddScreen(
            client: widget.contractsController.repository.client,
            session: widget.session,
            type: selected,
          );
        },
        transitionDuration: const Duration(milliseconds: 280),
        reverseTransitionDuration: const Duration(milliseconds: 210),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.985, end: 1).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
    if (!mounted || created != true) return;

    switch (selected) {
      case MobileQuickAddType.customer:
        unawaited(widget.customersController.refreshSilently());
        break;
      case MobileQuickAddType.supplier:
        unawaited(widget.suppliersController.refreshSilently());
        break;
      case MobileQuickAddType.contract:
        unawaited(widget.contractsController.refreshSilently());
        break;
      case MobileQuickAddType.payment:
        setState(() => _liveRefreshRevision++);
        break;
    }
    unawaited(widget.dashboardController.refreshSilently());
    if (widget.financeController.canAccess) {
      unawaited(widget.financeController.refreshSilently());
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          context.scL10n.isArabic
              ? 'تمت الإضافة بنجاح.'
              : 'Added successfully.',
        ),
      ),
    );
  }

  void _openContract(int contractId) {
    final canOpenContractEditor =
        widget.contractsController.canEditContract ||
        widget.session.can('safecontracts_assign_contracts');
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => PremiumContractDetailsScreen(
          repository: ContractsRepository(
            widget.contractsController.repository.client,
          ),
          contractId: contractId,
          currency: widget.config.currency,
          onEditContract: canOpenContractEditor
              ? () => _openContractEdit(contractId)
              : null,
          onOpenLegacy: () => _openLegacyContract(contractId),
        ),
      ),
    );
  }

  void _openLegacyContract(int contractId) {
    final canOpenContractEditor =
        widget.contractsController.canEditContract ||
        widget.session.can('safecontracts_assign_contracts');
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => ContractDetailsScreen(
          controller: widget.contractsController,
          contractId: contractId,
          currency: widget.config.currency,
          onEditContract: canOpenContractEditor ? _openContractEdit : null,
        ),
      ),
    );
  }

  void _openContractEdit(int contractId) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => ContractEditScreen(
          contractsController: widget.contractsController,
          contractId: contractId,
        ),
      ),
    );
  }

  void _openDeepLink(SafeContractsDeepLink link) {
    final destination = switch (link.destination) {
      SafeContractsDeepLinkDestination.payments => MobileDestination.payments,
      SafeContractsDeepLinkDestination.contracts => MobileDestination.contracts,
      SafeContractsDeepLinkDestination.customers => MobileDestination.customers,
      SafeContractsDeepLinkDestination.followUps => MobileDestination.followUps,
    };
    if (!widget.policy.destinations.contains(destination)) {
      return;
    }
    _selectDestination(destination);
    switch (link.destination) {
      case SafeContractsDeepLinkDestination.contracts:
        _openContract(link.resourceId);
        break;
      case SafeContractsDeepLinkDestination.customers:
        unawaited(widget.customersController.openCustomer(link.resourceId));
        break;
      case SafeContractsDeepLinkDestination.payments:
      case SafeContractsDeepLinkDestination.followUps:
        break;
    }
  }
}

final class _QuickAddFab extends StatefulWidget {
  const _QuickAddFab({required this.tooltip, required this.onPressed});

  final String tooltip;
  final VoidCallback onPressed;

  @override
  State<_QuickAddFab> createState() => _QuickAddFabState();
}

final class _QuickAddFabState extends State<_QuickAddFab>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 430),
    );
    _scale = CurvedAnimation(parent: _controller, curve: Curves.easeOutBack);
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(
      scale: _scale,
      child: Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: SafeContractsVisual.roseGoldSoft, width: 3),
          boxShadow: [
            BoxShadow(
              color: SafeContractsVisual.roseGold.withValues(alpha: 0.30),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: FloatingActionButton(
          tooltip: widget.tooltip,
          onPressed: widget.onPressed,
          backgroundColor: SafeContractsVisual.roseGold,
          foregroundColor: Colors.white,
          elevation: 0,
          child: const Icon(Icons.add_rounded, size: 34),
        ),
      ),
    );
  }
}

final class _QuickAddSheet extends StatelessWidget {
  const _QuickAddSheet({required this.actions});

  final List<MobileQuickAddType> actions;

  @override
  Widget build(BuildContext context) {
    final arabic = context.scL10n.isArabic;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            arabic ? 'إضافة جديدة' : 'Quick add',
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              color: SafeContractsVisual.navy,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            arabic
                ? 'المتاح هنا حسب صلاحيات الإضافة الخاصة بحسابك.'
                : 'Only create actions allowed for your account appear here.',
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: SafeContractsVisual.muted),
          ),
          const SizedBox(height: 16),
          ...actions.indexed.map((entry) {
            final index = entry.$1;
            final action = entry.$2;
            return TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: 1),
              duration: Duration(milliseconds: 220 + (index * 70)),
              curve: Curves.easeOutCubic,
              builder: (context, value, child) {
                return Opacity(
                  opacity: value,
                  child: Transform.translate(
                    offset: Offset(0, 12 * (1 - value)),
                    child: child,
                  ),
                );
              },
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Material(
                  color: SafeContractsVisual.backgroundRaised,
                  borderRadius: BorderRadius.circular(18),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => Navigator.of(context).pop(action),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: SafeContractsVisual.roseGoldSoft,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(
                              mobileQuickAddIcon(action),
                              color: SafeContractsVisual.navy,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  mobileQuickAddLabel(context, action),
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  mobileQuickAddDescription(context, action),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: SafeContractsVisual.muted,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Directionality.of(context) == TextDirection.rtl
                                ? Icons.chevron_left_rounded
                                : Icons.chevron_right_rounded,
                            color: SafeContractsVisual.roseGoldDark,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}

final class _SafeContractsBottomNavigation extends StatelessWidget {
  const _SafeContractsBottomNavigation({
    required this.destinations,
    required this.selected,
    required this.labelFor,
    required this.onSelected,
  });

  final List<MobileDestination> destinations;
  final MobileDestination selected;
  final String Function(MobileDestination destination) labelFor;
  final ValueChanged<MobileDestination> onSelected;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          color: SafeContractsVisual.surface,
          border: Border(top: BorderSide(color: SafeContractsVisual.outline)),
          boxShadow: [
            BoxShadow(
              color: Color(0x205E5142),
              blurRadius: 18,
              offset: Offset(0, -4),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 8, 6, 6),
          child: Row(
            children: destinations
                .map((destination) {
                  final isSelected = destination == selected;
                  return Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => onSelected(destination),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? SafeContractsVisual.roseGoldSoft.withValues(
                                  alpha: 0.86,
                                )
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedScale(
                              scale: isSelected ? 1.08 : 1,
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOutBack,
                              child: Icon(
                                _icon(destination),
                                color: isSelected
                                    ? SafeContractsVisual.navy
                                    : SafeContractsVisual.muted,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              labelFor(destination),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    color: isSelected
                                        ? SafeContractsVisual.navy
                                        : SafeContractsVisual.muted,
                                    fontWeight: isSelected
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                })
                .toList(growable: false),
          ),
        ),
      ),
    );
  }
}

String _label(SafeContractsLocalizations l10n, MobileDestination destination) {
  if (destination == MobileDestination.dashboardTwo) {
    return l10n.isArabic ? 'لوحة تحكم اتنين' : 'Dashboard Two';
  }
  return l10n.t(switch (destination) {
    MobileDestination.dashboard => 'Dashboard',
    MobileDestination.dashboardTwo => 'Dashboard Two',
    MobileDestination.customers => 'Customers',
    MobileDestination.suppliers => 'Suppliers',
    MobileDestination.contracts => 'Contracts',
    MobileDestination.payments => 'Payments',
    MobileDestination.finance => 'Finance',
    MobileDestination.collections => 'Collections',
    MobileDestination.followUps => 'Follow-up',
    MobileDestination.notifications => 'Notifications',
    MobileDestination.export => 'Excel export',
    MobileDestination.profile => 'Profile',
  });
}

IconData _icon(MobileDestination destination) {
  return switch (destination) {
    MobileDestination.dashboard => Icons.home_rounded,
    MobileDestination.dashboardTwo => Icons.dashboard_customize_outlined,
    MobileDestination.customers => Icons.people_alt_outlined,
    MobileDestination.suppliers => Icons.local_shipping_outlined,
    MobileDestination.contracts => Icons.folder_copy_outlined,
    MobileDestination.payments => Icons.receipt_long_outlined,
    MobileDestination.finance => Icons.account_balance_wallet_outlined,
    MobileDestination.collections => Icons.payments_outlined,
    MobileDestination.followUps => Icons.timeline_outlined,
    MobileDestination.notifications => Icons.notifications_outlined,
    MobileDestination.export => Icons.file_download_outlined,
    MobileDestination.profile => Icons.person_outline,
  };
}
