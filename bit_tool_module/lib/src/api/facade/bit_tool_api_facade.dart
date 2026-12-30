import 'package:dio/dio.dart';

import '../client/api_client.dart';
import '../config/api_config.dart';
import '../config/endpoint_descriptor.dart';
import '../modules/calculator/calculator_api_service.dart';
import '../modules/calendar/calendar_api_service.dart';
import '../modules/contacts/contacts_api_service.dart';
import '../modules/currency/currency_rate_service.dart';
import '../modules/notes/notes_api_service.dart';
import '../modules/notifications/notifications_api_service.dart';
import '../modules/user_profile/user_profile_api_service.dart';
import '../modules/weather/weather_api_service.dart';
import '../registry/bit_tool_api_registry.dart';

/// Unified entrypoint for integrating Bit Tool module APIs into a host application.
///
/// Authentication is decoupled: provide a [tokenProvider] callback or [staticToken]
/// from the host app (such as Cliks Business). Login APIs are intentionally excluded.
class BitToolApiModule {
  final BitToolApiConfig config;
  final BitToolApiClient client;

  // Feature Module Services
  late final ContactsApiService contacts;
  late final NotesApiService notes;
  late final CalendarApiService calendar;
  late final CalculatorApiService calculator;
  late final NotificationsApiService notifications;
  late final WeatherApiService weather;
  late final CurrencyRateService currency;
  late final UserProfileApiService userProfile;

  BitToolApiModule({
    BitToolApiConfig? config,
    BitToolTokenProvider? tokenProvider,
    String? staticToken,
    Dio? customDio,
    bool Function()? isCurrent,
  })  : config = config ?? const BitToolApiConfig(),
        client = BitToolApiClient(
          dio: customDio,
          tokenProvider: tokenProvider,
          staticToken: staticToken,
          timeout: config?.timeout ?? const Duration(seconds: 15),
          authorizedOrigins: _origins(config ?? const BitToolApiConfig()),
          isCurrent: isCurrent,
        ) {
    // Share a single Dio-backed BitToolApiClient across all module services
    // so TCP/TLS connections and gzip headers are reused.
    contacts = ContactsApiService(client: client, config: this.config);
    notes = NotesApiService(client: client, config: this.config);
    calendar = CalendarApiService(client: client, config: this.config);
    calculator = CalculatorApiService(client: client, config: this.config);
    notifications = NotificationsApiService(client: client, config: this.config);
    weather = WeatherApiService(client: client);
    currency = CurrencyRateService(client: client);
    userProfile = UserProfileApiService(client: client, config: this.config);
  }

  static Set<String> _origins(BitToolApiConfig config) => {
        for (final url in [
          config.baseUrl,
          config.contactsBaseUrl,
          config.notesBaseUrl,
          config.calendarBaseUrl,
          config.calculatorBaseUrl,
          config.userProfileBaseUrl
        ])
          Uri.parse(url).origin,
      };

  /// Access to the central API metadata registry listing all module endpoints.
  List<EndpointDescriptor> get allEndpoints => BitToolApiRegistry.allEndpoints;

  /// Returns endpoints filtered by module name.
  List<EndpointDescriptor> getEndpointsByModule(String module) =>
      BitToolApiRegistry.getEndpointsByModule(module);

  /// Searches endpoints by keyword.
  List<EndpointDescriptor> searchEndpoints(String query) =>
      BitToolApiRegistry.search(query);
}

