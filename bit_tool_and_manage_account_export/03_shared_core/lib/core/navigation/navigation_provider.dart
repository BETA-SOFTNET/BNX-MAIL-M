import 'package:flutter_riverpod/flutter_riverpod.dart';

enum AppModule {
  books,
  payments,
  social,
  profile,
}

enum AppRoute {
  dashboard,
  profile,
  manageAccount,
  meetup,
  billing,
  simpleBilling,
  people,
  accounting, 
  expenses,
  gst,
  sales,
  customers,
  returns,
  purchase,
  suppliers,
  registerSupplier,
  inventory,
  products,
  stock,
  warehouse,
  showrooms,
  subIds,
  hr,
  staff,
  attendance,
  payroll,
  pos,
  reports,
  marketing,
  rewards,
  barcodeGen,
  auditHub,
  fintech,
  subscription,
  settings,
  storage,
  help,
  betaClub,
  wallet,
  transaction,
  segregation,
  splitCollect,
  planner,
  newInvoice,
  recordExpense,
  lodgeStaffClaim,
  generateEWayBill,
  generateEInvoice,
  invoiceTemplates,
  newSalesOrder,
  addCustomer,
  newCustomerReturn,
  newSupplierReturn,
  newPO,
  newPurchaseBill,
  purchaseReturn,
  registerProduct,
  adjustStock,
  warehouseTransfer,
  registerWarehouse,
  goodsInwardReceipt,
  interWarehouseTransfer,
  secureAuditExport,
  recordAccountingEntry,
  manualPunchEntry,
  regularizeMissedPunch,
  allocateEmployeeLoan,
  processMonthlyPayroll,
  disburseSalaryAdvance,
  scheduleReturnReminder,
  falc,
}

class NavigationState {
  final AppModule currentModule;
  final AppRoute currentRoute;
  final Map<AppModule, AppRoute> lastRoutesByModule;

  static const Map<AppModule, AppRoute> defaultRoutesByModule = {
    AppModule.books: AppRoute.dashboard,
    AppModule.payments: AppRoute.people,
    AppModule.social: AppRoute.betaClub,
    AppModule.profile: AppRoute.profile,
  };

  NavigationState({
    this.currentModule = AppModule.books,
    this.currentRoute = AppRoute.dashboard,
    Map<AppModule, AppRoute>? lastRoutesByModule,
  }) : lastRoutesByModule = Map.unmodifiable(
         lastRoutesByModule ?? defaultRoutesByModule,
       );

  NavigationState copyWith({
    AppModule? currentModule,
    AppRoute? currentRoute,
    Map<AppModule, AppRoute>? lastRoutesByModule,
  }) {
    return NavigationState(
      currentModule: currentModule ?? this.currentModule,
      currentRoute: currentRoute ?? this.currentRoute,
      lastRoutesByModule: lastRoutesByModule ?? this.lastRoutesByModule,
    );
  }
}

class NavigationNotifier extends StateNotifier<NavigationState> {
  NavigationNotifier() : super(NavigationState());

  void setModule(AppModule module) {
    if (state.currentModule == module) return;
    final updated = Map<AppModule, AppRoute>.from(state.lastRoutesByModule);
    updated[state.currentModule] = state.currentRoute;
    final restoredRoute =
        updated[module] ??
        NavigationState.defaultRoutesByModule[module] ??
        AppRoute.dashboard;
    state = state.copyWith(
      currentModule: module,
      currentRoute: restoredRoute,
      lastRoutesByModule: updated,
    );
  }

  void setRoute(AppRoute route) {
    AppModule module = state.currentModule;
    switch (route) {
      case AppRoute.people:
      case AppRoute.wallet:
      case AppRoute.transaction:
      case AppRoute.segregation:
      case AppRoute.splitCollect:
      case AppRoute.planner:
      case AppRoute.falc:
        module = AppModule.payments;
        break;
      case AppRoute.meetup:
      case AppRoute.betaClub:
        module = AppModule.social;
        break;
      case AppRoute.profile:
      case AppRoute.settings:
      case AppRoute.manageAccount:
      case AppRoute.storage:
        module = AppModule.profile;
        break;
      default:
        module = AppModule.books;
        break;
    }
    final updated = Map<AppModule, AppRoute>.from(state.lastRoutesByModule);
    updated[module] = route;
    state = state.copyWith(
      currentRoute: route,
      currentModule: module,
      lastRoutesByModule: updated,
    );
  }

  void setModuleAndRoute(AppModule module, AppRoute route) {
    final updated = Map<AppModule, AppRoute>.from(state.lastRoutesByModule);
    updated[module] = route;
    state = state.copyWith(
      currentModule: module,
      currentRoute: route,
      lastRoutesByModule: updated,
    );
  }
}

final navigationProvider = StateNotifierProvider<NavigationNotifier, NavigationState>((ref) {
  return NavigationNotifier();
});

/// Dedicated split-screen provider for mobile calculator view
final mobileCalculatorSplitScreenProvider = StateProvider<bool>((ref) => false);

/// Opens the full BitToolCalculatorModule in the main section area
final bitToolCalculatorMainViewProvider = StateProvider<bool>((ref) => false);

/// Controls visibility of the FIN-PRO button in the top navigation bar.
/// Visible only when ICAI verification and FIN-PRO subscription are active.
final finProTopButtonVisibleProvider = StateProvider<bool>((ref) => false);

