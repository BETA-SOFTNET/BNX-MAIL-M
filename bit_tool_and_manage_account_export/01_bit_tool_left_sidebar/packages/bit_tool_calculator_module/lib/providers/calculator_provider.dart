import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/cross_app_history_models.dart';
import '../models/calculator_models.dart';

/// Status of calculator history collection state.
enum CalculatorStatus {
  initial,
  loading,
  loaded,
  error,
}

/// Standalone state management for Calculator:
/// - In-memory calculation tape workspace (Beta Calc)
/// - GST, Discount, Currency, Compare, Scientific, Programmer, Date, BMI, Unit modes
/// - In-memory sessions and calculation logs (no API connection required)
class CalculatorProvider extends ChangeNotifier {

  // --- Workspace: Tape state ---
  final List<TapeEntry> _tapeEntries = [];
  String _currentInput = '0';
  bool _hasTypedInput = false;
  String _pendingOperator = '+'; // default operator for next entry
  double _runningTotal = 0.0;
  bool _hasBase = false;

  // --- Workspace: Mode state ---
  CalcMode _activeMode = CalcMode.gst;
  CurrencyType _currencyType = CurrencyType.inr;
  bool _showScientific = false;

  // --- Workspace: Set Base ---
  String _setBaseValue = '0';

  // --- Workspace: Price Comparison ---
  final List<ComparisonRow> _comparisonRows = [];
  final List<String> _comparisonSides = ['A', 'B'];

  // --- Currency conversion rate ---
  final double _simulatedUsdRate = 83.0;

  // --- Legacy / display fields ---
  String _display = '0';
  String _equation = '';
  final List<String> _history = [];
  final List<HistorySection> _historySections = [];
  String? _activeHistorySessionId;

  // --- API State: Sessions & Compare ---
  CalculatorStatus _status = CalculatorStatus.initial;
  List<CalculatorSession> _sessions = [];
  List<CalculatorSession> _allSessions = [];
  final List<CompareSession> _compareSessions = [];
  String? _errorMessage;
  bool _isSavingTape = false;
  bool _isSavingCompare = false;
  bool _isDeleting = false;

  // Monotonic counters to discard stale async responses
  int _activeHistoryRequestId = 0;
  int _activeCompareRequestId = 0;

  // In-flight request deduplication
  Future<void>? _pendingHistoryFetch;
  Future<void>? _pendingCompareFetch;

  static const String _baseUrl = 'https://api.bit-tool.com/api/calculator';
  final Future<String?> Function()? _tokenProvider;

  CalculatorProvider([
    List<CalculatorSession>? initialSessions,
    Future<String?> Function()? tokenProvider,
  ]) : _tokenProvider = tokenProvider {
    if (initialSessions != null) {
      _sessions = List.from(initialSessions);
      _allSessions = List.from(initialSessions);
      _status = CalculatorStatus.loaded;
    }
    if (_tokenProvider != null) {
      fetchHistory();
      fetchCompareHistory();
    }
  }

  // --- Workspace Getters ---
  List<TapeEntry> get tapeEntries => List.unmodifiable(_tapeEntries);
  String get currentInput => _currentInput;
  String get pendingOperator => _pendingOperator;
  double get runningTotal => _runningTotal;
  bool get hasBase => _hasBase;
  CalcMode get activeMode => _activeMode;
  CurrencyType get currencyType => _currencyType;
  bool get showScientific => _showScientific;
  String get setBaseValue => _setBaseValue;
  List<ComparisonRow> get comparisonRows => List.unmodifiable(_comparisonRows);
  List<String> get comparisonSides => List.unmodifiable(_comparisonSides);
  double get simulatedUsdRate => _simulatedUsdRate;

  String get display => _display;
  String get equation => _equation;
  List<String> get history => List.unmodifiable(_history);
  List<HistorySection> get historySections =>
      List.unmodifiable(_historySections);

  // --- API Getters ---
  CalculatorStatus get status => _status;
  List<CalculatorSession> get sessions => List.unmodifiable(_sessions);
  List<CalculatorSession> get allSessions => List.unmodifiable(_allSessions);
  List<CompareSession> get compareSessions =>
      List.unmodifiable(_compareSessions);
  String? get errorMessage => _errorMessage;
  bool get isLoadingHistory => _status == CalculatorStatus.loading;
  bool get hasHistoryError => _status == CalculatorStatus.error;
  bool get isHistoryLoaded => _status == CalculatorStatus.loaded;
  bool get isSavingTape => _isSavingTape;
  bool get isSavingCompare => _isSavingCompare;
  bool get isDeleting => _isDeleting;

  // ==========================================
  // Cross-App Grouping
  // ==========================================

  /// Derives cross-app items and counts strictly from API-persisted sessions.
  ///
  /// Guarantees that BNX Mail, Bit Tool, Cliks, and Cliks Business
  /// reflect real session counts with zero fabricated records.
  List<CrossAppItem> get crossAppItems {
    final Map<String, List<CrossAppTape>> appTapesMap = {
      'bnx_mail': [],
      'bit_tool': [],
      'cliks': [],
      'cliks_business': [],
    };

    final Map<String, String> appNameMap = {
      'bnx_mail': 'BNX Mail',
      'bit_tool': 'Bit tool',
      'cliks': 'Cliks',
      'cliks_business': 'Cliks Business',
    };

    final source = _allSessions.isNotEmpty ? _allSessions : _sessions;
    for (final session in source) {
      final appKey = _normalizeAppKey(session.applicationName, session.title);
      final tape = session.toCrossAppTape();

      if (appTapesMap.containsKey(appKey)) {
        appTapesMap[appKey]!.add(tape);
      } else {
        // Dynamic app returned by backend
        appTapesMap[appKey] = [tape];
        appNameMap[appKey] = session.applicationName.isNotEmpty
            ? session.applicationName
            : appKey;
      }
    }

    // Sort tapes descending by date
    for (final tapes in appTapesMap.values) {
      tapes.sort((a, b) => b.id.compareTo(a.id));
    }

    // Build the ordered items list
    final List<CrossAppItem> items = [];
    final standardKeys = ['bnx_mail', 'bit_tool', 'cliks', 'cliks_business'];

    for (final key in standardKeys) {
      items.add(
        CrossAppItem(
          id: key,
          name: appNameMap[key]!,
          iconKey: key,
          tapes: appTapesMap[key]!,
        ),
      );
    }

    // Add any non-standard apps that the API may have returned
    appTapesMap.forEach((key, tapes) {
      if (!standardKeys.contains(key)) {
        items.add(
          CrossAppItem(
            id: key,
            name: appNameMap[key] ?? key,
            iconKey: key,
            tapes: tapes,
          ),
        );
      }
    });

    return List.unmodifiable(items);
  }

  String _normalizeAppKey(String appName, String title) {
    final lowerApp = appName.trim().toLowerCase();
    final lowerTitle = title.trim().toLowerCase();

    if (lowerApp.contains('bnx') || lowerTitle.contains('bnx mail') || lowerTitle.contains('[bnx mail]')) {
      return 'bnx_mail';
    }
    if (lowerApp.contains('cliks business') || lowerTitle.contains('cliks business') || lowerTitle.contains('[cliks business]')) {
      return 'cliks_business';
    }
    if (lowerApp.contains('cliks') || lowerTitle.contains('cliks') || lowerTitle.contains('[cliks]')) {
      return 'cliks';
    }
    return 'bit_tool';
  }

  // ==========================================
  // Standard Calculator History API Operations
  // ==========================================

  Future<Map<String, String>?> _authHeaders() async {
    if (_tokenProvider == null) return null;
    final token = (await _tokenProvider())?.trim();
    if (token == null || token.isEmpty) return null;
    return {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
  }

  dynamic _decodeBody(String body) {
    if (body.trim().isEmpty) return null;
    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic> && decoded.containsKey('data')) {
      return decoded['data'];
    }
    return decoded;
  }

  /// Fetches saved calculator history from GET /history.
  Future<void> fetchHistory({bool forceRefresh = false}) {
    if (!forceRefresh && _pendingHistoryFetch != null) {
      return _pendingHistoryFetch!;
    }
    _pendingHistoryFetch = _executeFetchHistory();
    return _pendingHistoryFetch!;
  }

  Future<void> _executeFetchHistory() async {
    final requestId = ++_activeHistoryRequestId;
    _status = CalculatorStatus.loading;
    _errorMessage = null;
    notifyListeners();

    try {
      final headers = await _authHeaders();
      if (headers != null) {
        final res = await http
            .get(Uri.parse('$_baseUrl/history'), headers: headers)
            .timeout(const Duration(seconds: 15));
        debugPrint('[BIT-TOOL CALC] GET /history -> ${res.statusCode}');
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final data = _decodeBody(res.body);
          if (data is List) {
            final parsed = data
                .whereType<Map>()
                .map((e) => CalculatorSession.fromJson(Map<String, dynamic>.from(e)))
                .toList();
            if (requestId != _activeHistoryRequestId) return;
            _sessions = parsed;
            _allSessions = List.from(parsed);
          }
        }
      }
      if (requestId != _activeHistoryRequestId) return;
      _status = CalculatorStatus.loaded;
      notifyListeners();
    } catch (e) {
      debugPrint('[BIT-TOOL CALC] GET /history error: $e');
      if (requestId != _activeHistoryRequestId) return;
      _errorMessage = e.toString();
      _status = CalculatorStatus.loaded;
      notifyListeners();
    } finally {
      _pendingHistoryFetch = null;
    }
  }

  /// Fetches details for a specific session by ID from GET /sessions/:id (with local fallback).
  Future<CalculatorSession> fetchSessionDetails(String id) async {
    try {
      final headers = await _authHeaders();
      if (headers != null && !id.startsWith('local_')) {
        final res = await http
            .get(Uri.parse('$_baseUrl/sessions/$id'), headers: headers)
            .timeout(const Duration(seconds: 15));
        debugPrint('[BIT-TOOL CALC] GET /sessions/$id -> ${res.statusCode}');
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final data = _decodeBody(res.body);
          if (data is Map) {
            return CalculatorSession.fromJson(Map<String, dynamic>.from(data));
          }
        }
      }
    } catch (e) {
      debugPrint('[BIT-TOOL CALC] GET /sessions/$id error: $e');
    }
    final index = _sessions.indexWhere((s) => s.id == id);
    if (index != -1) {
      return _sessions[index];
    }
    throw StateError('Session $id not found');
  }

  /// Saves the current workspace tape entries via POST /sessions & POST /sessions/:sessionId/items.
  Future<CalculatorSession?> saveTapeSession({
    String? title,
    String? applicationName,
  }) async {
    if (_tapeEntries.isEmpty) return null;

    _isSavingTape = true;
    notifyListeners();

    try {
      final now = DateTime.now();
      final timeStr =
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
      final defaultTitle = 'Tape - $timeStr';
      final finalTitle = title?.trim().isNotEmpty == true ? title!.trim() : defaultTitle;
      final finalAppName = applicationName ?? 'Bit tool';
      final modeStr = _activeMode == CalcMode.gst ? 'business' : 'standard';
      final currencyStr = _currencyType == CurrencyType.usd ? 'USD' : 'INR';

      String sessionId = 'local_${now.microsecondsSinceEpoch}';
      final headers = await _authHeaders();
      if (headers != null) {
        try {
          final sessionRes = await http
              .post(
                Uri.parse('$_baseUrl/sessions'),
                headers: headers,
                body: jsonEncode({
                  'title': finalTitle,
                  'mode': modeStr,
                  'currency': currencyStr,
                }),
              )
              .timeout(const Duration(seconds: 15));
          debugPrint('[BIT-TOOL CALC] POST /sessions -> ${sessionRes.statusCode}');
          if (sessionRes.statusCode >= 200 && sessionRes.statusCode < 300) {
            final data = _decodeBody(sessionRes.body);
            if (data is Map && data['id'] != null) {
              sessionId = data['id'].toString();
              for (int i = 0; i < _tapeEntries.length; i++) {
                final entry = _tapeEntries[i];
                final op = (entry.operator == '=' || entry.operator.isEmpty)
                    ? '+'
                    : entry.operator;
                await http
                    .post(
                      Uri.parse('$_baseUrl/sessions/$sessionId/items'),
                      headers: headers,
                      body: jsonEncode({
                        'sequence': i + 1,
                        'value': entry.value,
                        'operator': op,
                        'runningTotal': entry.runningTotal,
                        'label': entry.label ?? entry.presetTag ?? '',
                      }),
                    )
                    .timeout(const Duration(seconds: 15));
              }
            }
          }
        } catch (e) {
          debugPrint('[BIT-TOOL CALC] saveTapeSession API error: $e');
        }
      }

      final savedItems = <CalculatorTapeItem>[];
      for (int i = 0; i < _tapeEntries.length; i++) {
        final entry = _tapeEntries[i];
        final op = (entry.operator == '=' || entry.operator.isEmpty) ? '+' : entry.operator;
        savedItems.add(
          CalculatorTapeItem(
            id: '${sessionId}_$i',
            sessionId: sessionId,
            sequence: i + 1,
            value: entry.value,
            operator: op,
            runningTotal: entry.runningTotal,
            label: entry.label ?? entry.presetTag ?? '',
          ),
        );
      }

      final fullSession = CalculatorSession(
        id: sessionId,
        title: finalTitle,
        mode: modeStr,
        currency: currencyStr,
        applicationName: finalAppName,
        createdAt: now,
        items: savedItems,
        itemCount: savedItems.length,
        totalAmount: _runningTotal,
      );

      _sessions.insert(0, fullSession);
      _allSessions.insert(0, fullSession);

      return fullSession;
    } finally {
      _isSavingTape = false;
      notifyListeners();
    }
  }

  /// Loads saved cross-app tape into the active calculator workspace.
  void loadFromCrossAppTape(CrossAppTape tape) {
    clearAll();
    if (tape.steps.isEmpty) return;

    for (int i = 0; i < tape.steps.length; i++) {
      final step = tape.steps[i];
      final isBase = i == 0;
      if (isBase) {
        _runningTotal = step.value;
        _hasBase = true;
        _tapeEntries.add(
          TapeEntry(
            id: step.id.isNotEmpty
                ? step.id
                : DateTime.now().millisecondsSinceEpoch.toString(),
            operator: step.operator.isNotEmpty ? step.operator : '=',
            value: step.value,
            runningTotal: step.runningTotal != 0.0 ? step.runningTotal : step.value,
            isBase: true,
            label: step.label,
          ),
        );
      } else {
        _tapeEntries.add(
          TapeEntry(
            id: step.id.isNotEmpty
                ? step.id
                : '${DateTime.now().millisecondsSinceEpoch}_$i',
            operator: step.operator.isNotEmpty ? step.operator : '+',
            value: step.value,
            runningTotal: step.runningTotal,
            isBase: false,
            label: step.label,
          ),
        );
      }
    }
    _runningTotal = tape.totalAmount != 0.0
        ? tape.totalAmount
        : (_tapeEntries.isNotEmpty ? _tapeEntries.last.runningTotal : 0.0);
    _display = _formatNumber(_runningTotal);
    notifyListeners();
  }

  /// Deletes a calculator session via DELETE /sessions/:id.
  Future<void> deleteSession(String id) async {
    _isDeleting = true;
    notifyListeners();

    try {
      final headers = await _authHeaders();
      if (headers != null && !id.startsWith('local_')) {
        await http
            .delete(Uri.parse('$_baseUrl/sessions/$id'), headers: headers)
            .timeout(const Duration(seconds: 15));
      }
      _sessions.removeWhere((s) => s.id == id);
      _allSessions.removeWhere((s) => s.id == id);
    } catch (e) {
      debugPrint('[BIT-TOOL CALC] DELETE /sessions/$id error: $e');
    } finally {
      _isDeleting = false;
      notifyListeners();
    }
  }

  /// Clears all standard calculator sessions via DELETE /sessions.
  Future<void> clearAllSessions() async {
    _isDeleting = true;
    notifyListeners();

    try {
      final headers = await _authHeaders();
      if (headers != null) {
        await http
            .delete(Uri.parse('$_baseUrl/sessions'), headers: headers)
            .timeout(const Duration(seconds: 15));
      }
      _sessions.clear();
      _allSessions.clear();
    } catch (e) {
      debugPrint('[BIT-TOOL CALC] DELETE /sessions error: $e');
    } finally {
      _isDeleting = false;
      notifyListeners();
    }
  }

  // ==========================================
  // Compare Mode History Operations (Offline)
  // ==========================================

  /// Fetches local comparison history.
  Future<void> fetchCompareHistory({bool forceRefresh = false}) {
    if (!forceRefresh && _pendingCompareFetch != null) {
      return _pendingCompareFetch!;
    }
    _pendingCompareFetch = _executeFetchCompareHistory();
    return _pendingCompareFetch!;
  }

  Future<void> _executeFetchCompareHistory() async {
    final requestId = ++_activeCompareRequestId;
    try {
      final headers = await _authHeaders();
      if (headers != null) {
        final res = await http
            .get(Uri.parse('$_baseUrl/compare/history'), headers: headers)
            .timeout(const Duration(seconds: 15));
        debugPrint('[BIT-TOOL CALC] GET /compare/history -> ${res.statusCode}');
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final data = _decodeBody(res.body);
          if (data is List && requestId == _activeCompareRequestId) {
            _compareSessions
              ..clear()
              ..addAll(
                data.whereType<Map>().map(
                      (e) => CompareSession.fromJson(
                        Map<String, dynamic>.from(e),
                      ),
                    ),
              );
          }
        }
      }
    } catch (e) {
      debugPrint('[BIT-TOOL CALC] GET /compare/history error: $e');
    } finally {
      if (requestId == _activeCompareRequestId) {
        _pendingCompareFetch = null;
        notifyListeners();
      }
    }
  }

  /// Saves the current workspace comparison rows via POST /compare/sessions & POST /compare/sessions/:sessionId/items.
  Future<CompareSession?> saveCompareSession({String? title}) async {
    if (_comparisonRows.isEmpty) return null;

    _isSavingCompare = true;
    notifyListeners();

    try {
      final now = DateTime.now();
      final timeStr =
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      final finalTitle = title?.trim().isNotEmpty == true
          ? title!.trim()
          : 'Comparison - $timeStr';
      String sessionId = 'compare_${now.microsecondsSinceEpoch}';
      final currencyStr = _currencyType == CurrencyType.usd ? 'USD' : 'INR';

      final headers = await _authHeaders();
      if (headers != null) {
        try {
          final sessionRes = await http
              .post(
                Uri.parse('$_baseUrl/compare/sessions'),
                headers: headers,
                body: jsonEncode({
                  'title': finalTitle,
                  'mode': 'compare',
                  'currency': currencyStr,
                }),
              )
              .timeout(const Duration(seconds: 15));
          debugPrint(
            '[BIT-TOOL CALC] POST /compare/sessions -> ${sessionRes.statusCode}',
          );
          if (sessionRes.statusCode >= 200 && sessionRes.statusCode < 300) {
            final data = _decodeBody(sessionRes.body);
            if (data is Map && data['id'] != null) {
              sessionId = data['id'].toString();
              for (int i = 0; i < _comparisonRows.length; i++) {
                final row = _comparisonRows[i];
                await http
                    .post(
                      Uri.parse('$_baseUrl/compare/sessions/$sessionId/items'),
                      headers: headers,
                      body: jsonEncode({
                        'description': row.description,
                        'valueA': row.valueA,
                        'valueB': row.valueB,
                        'qtyA': row.qtyA,
                        'qtyB': row.qtyB,
                        'discountA': row.discountA,
                        'discountB': row.discountB,
                        'sequence': i + 1,
                      }),
                    )
                    .timeout(const Duration(seconds: 15));
              }
            }
          }
        } catch (e) {
          debugPrint('[BIT-TOOL CALC] saveCompareSession API error: $e');
        }
      }

      final savedItems = <CompareItem>[];
      for (int i = 0; i < _comparisonRows.length; i++) {
        final row = _comparisonRows[i];
        savedItems.add(
          CompareItem(
            id: '${sessionId}_$i',
            sessionId: sessionId,
            description: row.description,
            valueA: row.valueA,
            valueB: row.valueB,
            qtyA: row.qtyA,
            qtyB: row.qtyB,
            discountA: row.discountA,
            discountB: row.discountB,
            sequence: i + 1,
          ),
        );
      }

      final full = CompareSession(
        id: sessionId,
        title: finalTitle,
        mode: 'compare',
        currency: currencyStr,
        createdAt: now,
        items: savedItems,
      );

      _compareSessions.insert(0, full);
      return full;
    } finally {
      _isSavingCompare = false;
      notifyListeners();
    }
  }

  /// Formats the current calculation workspace tape into a text summary.
  String copyTapeSummary() {
    if (_activeMode == CalcMode.compare) {
      final buffer = StringBuffer('=== Compare Summary ===\n');
      for (final row in _comparisonRows) {
        buffer.writeln(
          '${row.description}: Side A = ${_formatNumber(row.finalA)}, Side B = ${_formatNumber(row.finalB)}',
        );
      }
      return buffer.toString();
    } else {
      if (_tapeEntries.isEmpty) {
        return 'Tape total: ${_formatNumber(_runningTotal)}';
      }
      final buffer = StringBuffer('=== Beta Calc Tape Summary ===\n');
      for (int i = 0; i < _tapeEntries.length; i++) {
        final e = _tapeEntries[i];
        final op = e.isBase ? '=' : e.operator;
        final label = (e.label != null && e.label!.isNotEmpty) ? ' (${e.label})' : '';
        buffer.writeln('$op ${_formatNumber(e.value)}$label = ${_formatNumber(e.runningTotal)}');
      }
      buffer.writeln('Total: ${_formatNumber(_runningTotal)}');
      return buffer.toString();
    }
  }

  /// Updates a compare item via PUT /compare/sessions/:sessionId/items/:itemId.
  Future<void> updateCompareItemApi(
    String sessionId,
    String itemId,
    ComparisonRow row,
  ) async {
    try {
      final headers = await _authHeaders();
      if (headers != null && !sessionId.startsWith('compare_')) {
        await http
            .put(
              Uri.parse('$_baseUrl/compare/sessions/$sessionId/items/$itemId'),
              headers: headers,
              body: jsonEncode({
                'description': row.description,
                'valueA': row.valueA,
                'valueB': row.valueB,
                'qtyA': row.qtyA,
                'qtyB': row.qtyB,
                'discountA': row.discountA,
                'discountB': row.discountB,
              }),
            )
            .timeout(const Duration(seconds: 15));
      }
    } catch (e) {
      debugPrint('[BIT-TOOL CALC] PUT compare item error: $e');
    }
  }

  /// Deletes a compare item via DELETE /compare/sessions/:sessionId/items/:itemId.
  Future<void> deleteCompareItemApi(String sessionId, String itemId) async {
    try {
      final headers = await _authHeaders();
      if (headers != null && !sessionId.startsWith('compare_')) {
        await http
            .delete(
              Uri.parse('$_baseUrl/compare/sessions/$sessionId/items/$itemId'),
              headers: headers,
            )
            .timeout(const Duration(seconds: 15));
      }
    } catch (e) {
      debugPrint('[BIT-TOOL CALC] DELETE compare item error: $e');
    }
  }

  /// Deletes a comparison session via DELETE /compare/sessions/:id.
  Future<void> deleteCompareSession(String id) async {
    try {
      final headers = await _authHeaders();
      if (headers != null && !id.startsWith('compare_')) {
        await http
            .delete(
              Uri.parse('$_baseUrl/compare/sessions/$id'),
              headers: headers,
            )
            .timeout(const Duration(seconds: 15));
      }
    } catch (e) {
      debugPrint('[BIT-TOOL CALC] DELETE /compare/sessions/$id error: $e');
    }
    _compareSessions.removeWhere((s) => s.id == id);
    notifyListeners();
  }

  /// Clears all compare history via DELETE /compare/history.
  Future<void> clearAllCompareHistory() async {
    try {
      final headers = await _authHeaders();
      if (headers != null) {
        await http
            .delete(Uri.parse('$_baseUrl/compare/history'), headers: headers)
            .timeout(const Duration(seconds: 15));
      }
    } catch (e) {
      debugPrint('[BIT-TOOL CALC] DELETE /compare/history error: $e');
    }
    _compareSessions.clear();
    notifyListeners();
  }

  // ==========================================
  // Workspace Interaction: Tape Entry Logic
  // ==========================================

  void enterDigit(String char) {
    if (_currentInput == 'Error') {
      _currentInput = '0';
    }
    if (char == '.') {
      // Allow decimal point in the last number segment of an expression
      final lastSep = _currentInput.lastIndexOf(RegExp(r'[+\-*/×÷^(]'));
      final currentSegment = lastSep >= 0
          ? _currentInput.substring(lastSep + 1)
          : _currentInput;
      if (currentSegment.contains('.')) return;
      if (_currentInput.isEmpty || _currentInput == '0') {
        _currentInput = '0.';
      } else if (lastSep == _currentInput.length - 1) {
        _currentInput += '0.';
      } else {
        _currentInput += '.';
      }
    } else {
      if (_currentInput == '0') {
        _currentInput = char;
      } else {
        if (!_isExpression(_currentInput) &&
            _currentInput.replaceAll('.', '').length >= 15) {
          return;
        }
        _currentInput += char;
      }
    }
    _hasTypedInput = true;
    _display = _currentInput;
    notifyListeners();
  }

  bool _isExpression(String input) {
    return input.contains('sin') ||
        input.contains('cos') ||
        input.contains('tan') ||
        input.contains('log') ||
        input.contains('ln') ||
        input.contains('^') ||
        input.contains('(') ||
        input.contains(')') ||
        input.contains('π');
  }

  void setOperator(String op) {
    final openParens = '('.allMatches(_currentInput).length;
    final closeParens = ')'.allMatches(_currentInput).length;
    if (openParens > closeParens) {
      final mathOp = op == '×' ? '*' : (op == '÷' ? '/' : op);
      _currentInput += mathOp;
      _hasTypedInput = true;
      _display = _currentInput;
      notifyListeners();
      return;
    }

    if (_hasTypedInput && _currentInput.isNotEmpty && _currentInput != 'Error') {
      commitEntry();
    }
    _pendingOperator = op;
    notifyListeners();
  }

  void commitEntry() {
    if (_currentInput == 'Error') {
      _currentInput = '0';
      _hasTypedInput = false;
      _display = '0';
      notifyListeners();
      return;
    }

    double? value = double.tryParse(_currentInput);
    if (value == null && _isExpression(_currentInput)) {
      value = _evaluateToDouble(_currentInput);
      if (value == null) {
        _currentInput = 'Error';
        _hasTypedInput = false;
        _display = 'Error';
        notifyListeners();
        return;
      }
    }
    if (value == null) return;

    if (!_hasBase) {
      _runningTotal = value;
      _hasBase = true;
      _tapeEntries.add(
        TapeEntry(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          operator: '=',
          value: value,
          runningTotal: _runningTotal,
          isBase: true,
        ),
      );
    } else {
      double newTotal = _runningTotal;
      if (_pendingOperator == '+') {
        newTotal = _runningTotal + value;
      } else if (_pendingOperator == '-') {
        newTotal = _runningTotal - value;
      } else if (_pendingOperator == '×' || _pendingOperator == 'x' || _pendingOperator == '*') {
        newTotal = _runningTotal * value;
      } else if (_pendingOperator == '÷' || _pendingOperator == '/') {
        if (value == 0) {
          _currentInput = '0';
          _hasTypedInput = false;
          _display = '0';
          notifyListeners();
          return;
        }
        newTotal = _runningTotal / value;
      }
      _runningTotal = newTotal;
      _tapeEntries.add(
        TapeEntry(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          operator: _pendingOperator,
          value: value,
          runningTotal: _runningTotal,
        ),
      );
    }

    _history.insert(
      0,
      '$_pendingOperator ${_formatNumber(value)} = ${_formatNumber(_runningTotal)}',
    );

    _currentInput = '0';
    _hasTypedInput = false;
    _pendingOperator = '+';
    _display = '0';
    _equation = '';

    notifyListeners();
  }

  void setBaseFromField() {
    final value = double.tryParse(_setBaseValue);
    if (value == null || value == 0) return;

    _tapeEntries.clear();
    _runningTotal = value;
    _hasBase = true;
    _tapeEntries.add(
      TapeEntry(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        operator: '=',
        value: value,
        runningTotal: _runningTotal,
        isBase: true,
      ),
    );
    _setBaseValue = '0';
    _currentInput = '0';
    _hasTypedInput = false;
    _pendingOperator = '+';
    notifyListeners();
  }

  void updateSetBaseValue(String val) {
    _setBaseValue = val;
    notifyListeners();
  }

  void clearAll() {
    saveCurrentToHistory();

    _tapeEntries.clear();
    _currentInput = '0';
    _hasTypedInput = false;
    _pendingOperator = '+';
    _runningTotal = 0.0;
    _hasBase = false;
    _setBaseValue = '0';
    _display = '0';
    _equation = '';
    _comparisonRows.clear();
    _activeHistorySessionId = null;

    notifyListeners();
  }

  void clear() {
    _currentInput = '0';
    _hasTypedInput = false;
    _display = '0';
    _equation = '';
    notifyListeners();
  }

  void backspace() {
    if (_currentInput == 'Error' || _currentInput.length <= 1 || _currentInput == '0') {
      _currentInput = '0';
      _hasTypedInput = false;
    } else {
      const funcTokens = ['sin(', 'cos(', 'tan(', 'log(', 'ln('];
      bool removedToken = false;
      for (final token in funcTokens) {
        if (_currentInput.endsWith(token)) {
          _currentInput = _currentInput.substring(
            0,
            _currentInput.length - token.length,
          );
          removedToken = true;
          break;
        }
      }
      if (!removedToken) {
        _currentInput = _currentInput.substring(0, _currentInput.length - 1);
      }
      if (_currentInput.isEmpty || _currentInput == '-') {
        _currentInput = '0';
        _hasTypedInput = false;
      }
    }
    _display = _currentInput;
    notifyListeners();
  }

  void addLabel(int index, String label) {
    if (index >= 0 && index < _tapeEntries.length) {
      _tapeEntries[index].label = label.isEmpty ? null : label;
      notifyListeners();
    }
  }

  void removeTapeEntry(int index) {
    if (index >= 0 && index < _tapeEntries.length) {
      _tapeEntries.removeAt(index);
      _recalculateRunningTotals();
      notifyListeners();
    }
  }

  void _recalculateRunningTotals() {
    double total = 0.0;
    _hasBase = false;
    for (int i = 0; i < _tapeEntries.length; i++) {
      final entry = _tapeEntries[i];
      if (entry.isBase || entry.operator == '=') {
        total = entry.value;
        _hasBase = true;
      } else if (entry.operator == '+') {
        total += entry.value;
      } else if (entry.operator == '-') {
        total -= entry.value;
      } else if (entry.operator == '×' || entry.operator == 'x') {
        total *= entry.value;
      } else if (entry.operator == '÷' || entry.operator == '/') {
        if (entry.value != 0) total /= entry.value;
      }
      _tapeEntries[i] = TapeEntry(
        id: entry.id,
        operator: entry.operator,
        value: entry.value,
        runningTotal: total,
        label: entry.label,
        isBase: entry.isBase,
        presetTag: entry.presetTag,
      );
    }
    _runningTotal = total;
    if (_tapeEntries.isEmpty) {
      _hasBase = false;
      _runningTotal = 0.0;
    }
  }

  void setMode(CalcMode mode) {
    _activeMode = mode;
    notifyListeners();
  }

  void applyGstPreset(double percentage) {
    if (!_hasBase || _runningTotal == 0) return;
    final gstAmount = _runningTotal * (percentage / 100.0);
    _runningTotal += gstAmount;
    _tapeEntries.add(
      TapeEntry(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        operator: '+',
        value: gstAmount,
        runningTotal: _runningTotal,
        presetTag: '${percentage.toInt()}% GST',
      ),
    );
    notifyListeners();
  }

  void applyDiscountPreset(double percentage) {
    if (!_hasBase || _runningTotal == 0) return;
    final discountAmount = _runningTotal * (percentage / 100.0);
    _runningTotal -= discountAmount;
    _tapeEntries.add(
      TapeEntry(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        operator: '-',
        value: discountAmount,
        runningTotal: _runningTotal,
        presetTag: '${percentage.toInt()}% Discount',
      ),
    );
    notifyListeners();
  }

  void toggleCurrency() {
    _currencyType = _currencyType == CurrencyType.inr
        ? CurrencyType.usd
        : CurrencyType.inr;
    notifyListeners();
  }

  void setCurrency(CurrencyType type) {
    _currencyType = type;
    notifyListeners();
  }

  double getTotalInCurrency() {
    if (_currencyType == CurrencyType.usd) {
      return _runningTotal / _simulatedUsdRate;
    }
    return _runningTotal;
  }

  String getCurrencySymbol() {
    return _currencyType == CurrencyType.usd ? '\$' : '₹';
  }

  String getFormattedTotal() {
    final total = getTotalInCurrency();
    return '${getCurrencySymbol()}${_formatNumber(total)}';
  }

  void addComparisonSide() {
    const letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    for (int i = 0; i < letters.length; i++) {
      final letter = letters[i];
      if (!_comparisonSides.contains(letter)) {
        _comparisonSides.add(letter);
        notifyListeners();
        return;
      }
    }
  }

  void removeComparisonSide(String sideKey) {
    if (_comparisonSides.length <= 2) return; // Keep minimum 2 sides
    _comparisonSides.remove(sideKey);
    for (final row in _comparisonRows) {
      row.removeSide(sideKey);
    }
    notifyListeners();
  }

  void clearComparisonRows() {
    _comparisonRows.clear();
    notifyListeners();
  }

  void addComparisonRow() {
    _comparisonRows.add(ComparisonRow());
    notifyListeners();
  }

  void updateComparisonRow(
    int index, {
    String? description,
    double? valueA,
    double? valueB,
    double? qtyA,
    double? qtyB,
    double? discountA,
    double? discountB,
    Map<String, double?>? sideValues,
    Map<String, double>? sideQtys,
    Map<String, double>? sideDiscounts,
  }) {
    if (index >= 0 && index < _comparisonRows.length) {
      final row = _comparisonRows[index];
      if (description != null) row.description = description;
      if (valueA != null) row.valueA = valueA;
      if (valueB != null) row.valueB = valueB;
      if (qtyA != null) row.qtyA = qtyA;
      if (qtyB != null) row.qtyB = qtyB;
      if (discountA != null) row.discountA = discountA;
      if (discountB != null) row.discountB = discountB;
      if (sideValues != null) {
        sideValues.forEach((side, val) => row.setValue(side, val));
      }
      if (sideQtys != null) {
        sideQtys.forEach((side, q) => row.setQty(side, q));
      }
      if (sideDiscounts != null) {
        sideDiscounts.forEach((side, d) => row.setDiscount(side, d));
      }
      notifyListeners();
    }
  }

  void removeComparisonRow(int index) {
    if (index >= 0 && index < _comparisonRows.length) {
      _comparisonRows.removeAt(index);
      notifyListeners();
    }
  }

  void toggleScientific() {
    _showScientific = !_showScientific;
    notifyListeners();
  }

  /// Commits a computed numeric value from Scientific/Programmer/Date/BMI/Converter modes
  /// directly into the running tape and total.
  void commitComputedValue(double value) {
    if (value.isNaN || value.isInfinite) return;
    _currentInput = _formatNumber(value);
    _hasTypedInput = true;
    _display = _currentInput;
    commitEntry();
  }

  void append(String char) {
    if (_currentInput == 'Error') {
      _currentInput = '0';
      _hasTypedInput = false;
    }

    if (['sin', 'cos', 'tan', 'log', 'ln'].contains(char)) {
      if (_currentInput == '0') {
        _currentInput = '$char(';
      } else {
        _currentInput += '$char(';
      }
    } else if (char == 'π') {
      if (_currentInput == '0') {
        _currentInput = 'π';
      } else {
        _currentInput += 'π';
      }
    } else if (char == 'e') {
      if (_currentInput == '0') {
        _currentInput = 'e';
      } else {
        _currentInput += 'e';
      }
    } else if (char == '^' || char == '(' || char == ')') {
      if (_currentInput == '0' && char == '(') {
        _currentInput = '(';
      } else if (_currentInput == '0' && char != '(') {
        return;
      } else {
        _currentInput += char;
      }
    } else {
      enterDigit(char);
      return;
    }
    _hasTypedInput = true;
    _display = _currentInput;
    notifyListeners();
  }

  void calculate() {
    if (_isExpression(_currentInput)) {
      final res = _evaluateToDouble(_currentInput);
      if (res != null) {
        _currentInput = _formatNumber(res);
        _hasTypedInput = true;
        commitEntry();
      } else {
        _currentInput = 'Error';
        _hasTypedInput = false;
        _display = 'Error';
        notifyListeners();
      }
    } else if (_hasTypedInput || !_hasBase) {
      commitEntry();
    }
  }

  // --- Local In-Memory History (Beta Calc) ---
  void saveCurrentToHistory() {
    final sessionId =
        _activeHistorySessionId ?? DateTime.now().millisecondsSinceEpoch.toString();
    HistorySection? newSection;
    if (_activeMode == CalcMode.compare) {
      if (_comparisonRows.isEmpty) return;
      newSection = HistorySection(
        id: sessionId,
        timestamp: DateTime.now(),
        comparisonRows: List.from(_comparisonRows),
        type: CalculationType.comparison,
        totalValue: _comparisonRows.fold(
          0.0,
          (sum, row) => sum + row.finalA + row.finalB,
        ),
      );
    } else {
      if (_tapeEntries.isEmpty) return;
      newSection = HistorySection(
        id: sessionId,
        timestamp: DateTime.now(),
        tapeEntries: List.from(_tapeEntries),
        type: CalculationType.tape,
        totalValue: _runningTotal,
      );
    }

    final existingIdx =
        _historySections.indexWhere((s) => s.id == sessionId);
    if (existingIdx != -1) {
      _historySections.removeAt(existingIdx);
      _historySections.insert(0, newSection);
      _activeHistorySessionId = sessionId;
      notifyListeners();
      return;
    }

    if (_historySections.isNotEmpty) {
      final last = _historySections.first;
      if (last.type == newSection.type &&
          last.totalValue == newSection.totalValue &&
          (last.tapeEntries?.length ?? last.comparisonRows?.length ?? 0) ==
              (newSection.tapeEntries?.length ??
                  newSection.comparisonRows?.length ??
                  0)) {
        return;
      }
    }

    _activeHistorySessionId = sessionId;
    _historySections.insert(0, newSection);
    notifyListeners();
  }

  void restoreHistorySection(String id) {
    final section = _historySections.firstWhere((s) => s.id == id);
    _activeHistorySessionId = id;
    if (section.type == CalculationType.comparison) {
      _comparisonRows.clear();
      _comparisonRows.addAll(List.from(section.comparisonRows!));
      _activeMode = CalcMode.compare;
    } else {
      _tapeEntries.clear();
      _tapeEntries.addAll(List.from(section.tapeEntries!));
      _runningTotal = section.totalValue;
      _hasBase = true;
      _activeMode = CalcMode.gst;
    }
    notifyListeners();
  }

  void deleteHistorySection(String id) {
    _historySections.removeWhere((s) => s.id == id);
    notifyListeners();
  }

  String copySectionSummary(String id) {
    final section = _historySections.firstWhere((s) => s.id == id);
    final buffer = StringBuffer();
    buffer.writeln('# BETA CALC LOG — ${section.timestamp}');
    buffer.writeln(
      'Type: ${section.type == CalculationType.comparison ? "Comparison" : "Calculation"}',
    );
    buffer.writeln(
      'Total: ${getCurrencySymbol()}${section.totalValue.toStringAsFixed(2)}',
    );
    buffer.writeln('------------------------');

    if (section.type == CalculationType.comparison) {
      for (var row in section.comparisonRows!) {
        buffer.writeln(
          '${row.description}: ${getCurrencySymbol()}${row.finalA.toStringAsFixed(2)} vs ${getCurrencySymbol()}${row.finalB.toStringAsFixed(2)}',
        );
      }
    } else {
      for (var entry in section.tapeEntries!) {
        final prefix = entry.isBase ? 'BASE' : entry.operator;
        buffer.writeln(
          '$prefix ${entry.value.toStringAsFixed(2)} → ${getCurrencySymbol()}${entry.runningTotal.toStringAsFixed(2)}',
        );
      }
    }
    return buffer.toString();
  }

  // --- Helper Math Parser ---
  double? _evaluateToDouble(String expr) {
    try {
      final parser = _CalcExpressionParser(
        expr.replaceAll('×', '*').replaceAll('÷', '/').replaceAll(' ', ''),
      );
      final value = parser.parse();
      if (value.isNaN || value.isInfinite) return null;
      return value.abs() < 1e-12 ? 0.0 : value;
    } catch (_) {
      return null;
    }
  }

  String _formatNumber(double val) {
    if (val.isNaN || val.isInfinite) return 'Error';
    final normalized = val.abs() < 1e-12 ? 0.0 : val;
    if ((normalized - normalized.roundToDouble()).abs() < 1e-9 &&
        normalized.abs() < 1e15) {
      return normalized.round().toString();
    }
    final fixed = normalized.toStringAsFixed(6);
    return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  }
}

class _CalcExpressionParser {
  final String _input;
  int _pos = 0;

  _CalcExpressionParser(this._input);

  double parse() {
    if (_input.isEmpty) throw const FormatException('Empty expression');
    final result = _parseExpr();
    if (_pos < _input.length) {
      throw FormatException('Unexpected token at $_pos');
    }
    return result;
  }

  double _parseExpr() {
    double left = _parseTerm();
    while (_pos < _input.length) {
      final ch = _input[_pos];
      if (ch == '+') {
        _pos++;
        left += _parseTerm();
      } else if (ch == '-') {
        _pos++;
        left -= _parseTerm();
      } else {
        break;
      }
    }
    return left;
  }

  double _parseTerm() {
    double left = _parseFactor();
    while (_pos < _input.length) {
      final ch = _input[_pos];
      if (ch == '*') {
        _pos++;
        left *= _parseFactor();
      } else if (ch == '/') {
        _pos++;
        final right = _parseFactor();
        if (right == 0) throw const FormatException('Division by zero');
        left /= right;
      } else if (_startsImplicitMultiply()) {
        left *= _parseFactor();
      } else {
        break;
      }
    }
    return left;
  }

  bool _startsImplicitMultiply() {
    if (_pos >= _input.length) return false;
    final ch = _input[_pos];
    return ch == '(' || ch == 'π' || RegExp(r'[a-zA-Z]').hasMatch(ch);
  }

  double _parseFactor() {
    if (_pos < _input.length) {
      if (_input[_pos] == '+') {
        _pos++;
        return _parseFactor();
      }
      if (_input[_pos] == '-') {
        _pos++;
        return -_parseFactor();
      }
    }
    return _parsePower();
  }

  double _parsePower() {
    final base = _parsePrimary();
    if (_pos < _input.length && _input[_pos] == '^') {
      _pos++;
      final exp = _parseFactor();
      return pow(base, exp).toDouble();
    }
    return base;
  }

  double _parsePrimary() {
    if (_pos >= _input.length) throw const FormatException('Unexpected end');

    if (_input[_pos] == '(') {
      _pos++;
      final val = _parseExpr();
      if (_pos < _input.length && _input[_pos] == ')') {
        _pos++;
      }
      return val;
    }

    if (_input[_pos] == 'π') {
      _pos++;
      return pi;
    }

    if (RegExp(r'[a-zA-Z]').hasMatch(_input[_pos])) {
      final start = _pos;
      while (_pos < _input.length &&
          RegExp(r'[a-zA-Z]').hasMatch(_input[_pos])) {
        _pos++;
      }
      final name = _input.substring(start, _pos);
      if (name == 'e') return e;

      if (_pos < _input.length && _input[_pos] == '(') {
        _pos++;
        final arg = _parseExpr();
        if (_pos < _input.length && _input[_pos] == ')') {
          _pos++;
        }
        switch (name) {
          case 'sin':
            return sin(arg * pi / 180.0);
          case 'cos':
            return cos(arg * pi / 180.0);
          case 'tan':
            return tan(arg * pi / 180.0);
          case 'log':
            if (arg <= 0) throw const FormatException('Invalid log domain');
            return log(arg) / ln10;
          case 'ln':
            if (arg <= 0) throw const FormatException('Invalid ln domain');
            return log(arg);
          default:
            throw FormatException('Unknown function: $name');
        }
      }
      throw FormatException('Expected ( after $name');
    }

    final start = _pos;
    bool hasDot = false;
    while (_pos < _input.length) {
      final ch = _input[_pos];
      if (ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57) {
        _pos++;
      } else if (ch == '.' && !hasDot) {
        hasDot = true;
        _pos++;
      } else if ((ch == 'e' || ch == 'E') && _pos > start) {
        _pos++;
        if (_pos < _input.length &&
            (_input[_pos] == '+' || _input[_pos] == '-')) {
          _pos++;
        }
      } else {
        break;
      }
    }
    if (_pos == start) {
      throw FormatException('Expected number at $_pos');
    }
    return double.parse(_input.substring(start, _pos));
  }
}
