# Right-Side Bit Tool API Documentation & Analysis

Scope: Complete technical analysis of all APIs backing the Right-Side Bit Tool Utility Rail (MacOSRightUtilityRail, BetaCalculator, bit_tool_provider.dart, and bit_tool_api_module).
Project Impact: Read-only analysis document (no project source files modified).

1. Architecture & Base URLs Summary

The right-side Bit Tool panel in MacOSRightUtilityRail consumes bitToolApiModuleProvider, which wraps BitToolApiModule and BitToolApiConfig. Authentication is decoupled from login: the host app supplies its active Bearer token dynamically via TokenService.getAccessToken().

Base URLs Table
Module Base URL Auth Required Active in Right-Side Rail UI
User Profile / Cloud Status <https://api.bnxmail.com/api> Yes (Bearer) Yes (All Panel Headers)
Calculator <https://api.bit-tool.com/api/calculator> Yes (Bearer) Yes (Standard Sessions; Compare in module)
Calendar <https://api.bit-tool.com/api/calendar> Yes (Bearer) Yes (Events & Reminders; Categories/Notes/Search in module)
Contacts <https://api.bit-tool.com/api/contacts> Yes (Bearer) Yes (get-all, add, delete; get/update in module)
Notes <https://api.bit-tool.com/api/notes> Yes (Bearer) Yes (getNotes, create, update, delete; getById in module)
Weather & Geocoding <https://api.open-meteo.com/v1> / <https://api.bigdatacloud.net/data> No (Public) Yes (Forecast active; Reverse Geocode in module)
Notifications (Module) <https://api.bit-tool.com/api> Yes (Bearer) Available in bitToolNotificationsProvider (not on rail)
Currency (Module) <https://api.frankfurter.dev/v2> No (Public) Available in bitToolCurrencyRateProvider
Beta Apps / Keyboard None (Local UI / URL launcher) N/A Local only
2. Global Request Headers, Timeouts & Error Contract

Configured in BitToolApiClient (bit_tool_api_module/lib/src/client/api_client.dart) and BitToolApiConfig:

Timeout: 15 seconds per HTTP request.

Standard Headers:

json
{
  "Content-Type": "application/json",
  "Accept": "application/json",
  "Authorization": "Bearer <access_token_from_TokenService>"
}

204 / Empty Body Success Response: Normalized to:

json
{
  "success": true,
  "statusCode": 204
}

Standard Error Response Handling (4xx / 5xx): The client reads message, error, or msg from JSON responses and maps status codes to:

401 → BitToolUnauthorizedException
403 → BitToolForbiddenException
404 → BitToolNotFoundException
400 / 422 → BitToolValidationException
500+ → BitToolServerException

Example Error Output:

json
{
  "success": false,
  "message": "Unauthorized: Invalid or expired token"
}
3. Right-Side Bit Tool UI Overview

The right-side vertical rail (MacOSRightUtilityRail) has 7 buttons:

Beta (beta) — Launches web URLs (<https://cliks.co.in>, <https://mail.bnxmail.com>, <https://b2auth.com>) or switches internal panels/routes. No API calls.
Calendar (calendar) — Uses Calendar API + Notes API (for Calendar modal's "Add Note" tab).
Calculator (calculator) — Uses Calculator API (BetaCalculator).
Contacts (contacts) — Uses Contacts API.
Keyboard (keyboard) — Pure local on-screen keyboard buffer + clipboard copy. No API calls.
Notes (notes) — Uses Notes API.
Weather (weather) — Uses Open-Meteo Forecast API.

Every panel header displays a Bit Tool Cloud status pill powered by the User Profile API (bitToolConnectionProvider).

1. Detailed API Reference (With Examples)
4.1 User Profile / Connection Status API
Base URL: <https://api.bnxmail.com/api>
Provider / Service: bitToolConnectionProvider → UserProfileApiService
Used in: Panel header connection badge (`Bit Tool Cloud: <email>`) across all right-side panels.

1) Get Current Authenticated User Profile
Method & Endpoint: GET <https://api.bnxmail.com/api/users/me>
Auth: `Authorization: Bearer <token>`
Input (Request): No body or query parameters.
Example Output (200 OK):
json
{
  "success": true,
  "message": "User profile retrieved successfully",
  "data": {
    "id": 28,
    "email": "<ravinew2004@bnxmail.com>",
    "firstName": "Ravi",
    "lastName": "Kumar",
    "fullName": "Ravi Kumar",
    "profilePictureUrl": null,
    "role": "ORG_ADMIN",
    "accountType": "BUSINESS",
    "storageUsed": 1024,
    "storageLimit": 5368709120,
    "isPrimary": true,
    "phoneNumber": "+919876543210",
    "recoveryEmail": "<ravi.recovery@example.com>",
    "organization": {
      "id": 6,
      "name": "Cliks Enterprise"
    }
  }
}
4.2 Calculator API (# BETA CALC)
Base URL: <https://api.bit-tool.com/api/calculator>
Provider / Service: bitToolCalculatorProvider → CalculatorApiService
Implementation Analysis:
Opening the Calculator panel calls loadSessions(), which hits GET /history and automatically falls back to GET /history/all if /history returns an empty list.
Saving a tape (_saveToHistory in BetaCalculator) first calls POST /sessions (applicationName: "Cliks Business"), and then loops through each tape row calling POST /sessions/:sessionId/items.
Currency conversion inside BetaCalculator (INR/USD) currently uses a local static constant (_usdRate = 83.5), while bitToolCurrencyRateProvider exposes live Frankfurter rates in the provider layer.
1) Get Calculator History
Method & Endpoint: GET <https://api.bit-tool.com/api/calculator/history>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (panel init & header Refresh button)
Input: None
Example Output (200 OK):
json
{
  "success": true,
  "data": [
    {
      "id": "sess_901",
      "title": "Calculated Log",
      "mode": "business",
      "currency": "INR",
      "applicationName": "Cliks Business",
      "totalAmount": 15554.0,
      "itemCount": 2,
      "createdAt": "2026-12-03T05:05:13.000Z",
      "updatedAt": "2026-12-03T05:05:13.000Z",
      "items": [
        {
          "id": "item_1",
          "sessionId": "sess_901",
          "sequence": 1,
          "value": 13181.36,
          "operator": "=",
          "runningTotal": 13181.36,
          "label": "Base"
        },
        {
          "id": "item_2",
          "sessionId": "sess_901",
          "sequence": 2,
          "value": 2372.64,
          "operator": "+",
          "runningTotal": 15554.0,
          "label": "18% GST"
        }
      ]
    }
  ]
}
1) Get Cross-App Calculator History (Fallback)
Method & Endpoint: GET <https://api.bit-tool.com/api/calculator/history/all>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (automatic fallback when GET /history is empty)
Input: None
Example Output (200 OK): Same array/envelope format of CalculatorSession objects as GET /history.
1) Create Calculator Session
Method & Endpoint: POST <https://api.bit-tool.com/api/calculator/sessions>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes
Example Input:
json
{
  "title": "Calculated Log",
  "mode": "business",
  "currency": "INR",
  "applicationName": "Cliks Business"
}
Example Output (201 Created):
json
{
  "success": true,
  "data": {
    "id": "sess_902",
    "title": "Calculated Log",
    "mode": "business",
    "currency": "INR",
    "applicationName": "Cliks Business",
    "totalAmount": 0,
    "itemCount": 0,
    "items": [],
    "createdAt": "2026-12-03T10:00:00.000Z"
  }
}
1) Add Tape Item to Session
Method & Endpoint: POST <https://api.bit-tool.com/api/calculator/sessions/:sessionId/items>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (called sequentially for each TapeEntry after POST /sessions)
Example Input:
json
{
  "sequence": 1,
  "value": 10000.0,
  "operator": "=",
  "runningTotal": 10000.0,
  "label": "Invoice Base"
}
Example Output (201 Created):
json
{
  "success": true,
  "data": {
    "id": "item_101",
    "sessionId": "sess_902",
    "sequence": 1,
    "value": 10000.0,
    "operator": "=",
    "runningTotal": 10000.0,
    "label": "Invoice Base",
    "createdAt": "2026-12-03T10:00:01.000Z"
  }
}
1) Delete Single Calculator Session
Method & Endpoint: DELETE <https://api.bit-tool.com/api/calculator/sessions/:id>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (trash icon on each tape archive card)
Input: Path parameter id (e.g., sess_901).
Example Output (200 OK):
json
{
  "success": true,
  "message": "Session deleted"
}
1) Clear All Calculator Sessions
Method & Endpoint: DELETE <https://api.bit-tool.com/api/calculator/sessions>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (CLEAR ALL button in TAPE ARCHIVES)
Input: None
Example Output (200 OK):
json
{
  "success": true,
  "message": "All calculator sessions cleared"
}
1) Additional Calculator Endpoints in CalculatorApiService (Compare Mode & Details)

These endpoints exist in CalculatorApiService (bit_tool_api_module) and BitToolApiConfig, though BetaCalculator currently uses standard session endpoints and keeps comparison rows locally in_comparisonRows:

Operation Method & Endpoint Example Input Body Example Output Summary
Get Session by ID GET /sessions/:id (None) { "data": { "id": "sess_901", "items": [...] } }
Get Compare History GET /compare/history (None) { "data": [{ "id": "cmp_1", "title": "Vendor Quote", "mode": "compare", "currency": "INR", "items": [...] }] }
Create Compare Session POST /compare/sessions {"title": "Vendor Quote", "mode": "compare", "currency": "INR"} { "data": { "id": "cmp_2", "title": "Vendor Quote", "mode": "compare", "currency": "INR", "items": [] } }
Add Compare Item POST /compare/sessions/:sessionId/items {"description": "Paper A4", "valueA": 250.0, "valueB": 230.0, "qtyA": 10, "qtyB": 10, "discountA": 5.0, "discountB": 0.0, "sequence": 1} { "data": { "id": "citem_1", "sessionId": "cmp_2", "description": "Paper A4", "valueA": 250.0, "valueB": 230.0, "qtyA": 10, "qtyB": 10, "discountA": 5.0, "discountB": 0.0, "sequence": 1 } }
Update Compare Item PUT /compare/sessions/:sessionId/items/:itemId {"valueB": 220.0, "discountB": 2.0} Updated CompareItem JSON
Delete Compare Item DELETE /compare/sessions/:sessionId/items/:itemId (None) {"success": true}
Delete Compare Session DELETE /compare/sessions/:id (None) {"success": true}
Clear Compare History DELETE /compare/history (None) {"success": true}
4.3 Calendar API
Base URL: <https://api.bit-tool.com/api/calendar>
Provider / Service: bitToolCalendarProvider → CalendarApiService
Implementation Analysis:
Selecting a month or tapping a day invokes loadForMonth(date), which calls GET /events/month followed by GET /reminders for the selected YYYY-MM-DD.
In the + Add overlay modal inside the Calendar drawer:
Event tab calls POST /calendar/events (passes default categoryId: "general").
Reminder tab calls POST /calendar/reminders.
Note tab routes to bitToolNotesProvider.createNote(...) → Notes API (POST <https://api.bit-tool.com/api/notes/create>), not /calendar/notes.

1) Get Month Events
Method & Endpoint: GET <https://api.bit-tool.com/api/calendar/events/month?year={YYYY}&month={MM}>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (month is zero-padded, e.g., year=2026&month=12)
Example Input URL: GET <https://api.bit-tool.com/api/calendar/events/month?year=2026&month=12>
Example Output (200 OK):
json
{
  "success": true,
  "data": [
    {
      "id": "evt_101",
      "title": "GST Monthly Filing",
      "description": "Submit GSTR-1 return",
      "startTime": "2026-12-10T09:00:00.000",
      "endTime": "2026-12-10T10:00:00.000",
      "date": "2026-12-10",
      "categoryId": "general",
      "applicationName": "Bit Tool",
      "location": "Online Portal"
    }
  ]
}
2) Create Calendar Event
Method & Endpoint: POST <https://api.bit-tool.com/api/calendar/events>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (Save event button in Calendar modal)
Example Input:
json
{
  "title": "Vendor Settlement Call",
  "startTime": "2026-12-03T09:00:00.000",
  "endTime": "2026-12-03T10:00:00.000",
  "categoryId": "general",
  "description": "Review Q4 pending invoices"
}
Example Output (201 Created):
json
{
  "success": true,
  "data": {
    "id": "evt_102",
    "title": "Vendor Settlement Call",
    "description": "Review Q4 pending invoices",
    "startTime": "2026-12-03T09:00:00.000",
    "endTime": "2026-12-03T10:00:00.000",
    "categoryId": "general",
    "applicationName": "Bit Tool",
    "createdAt": "2026-12-03T08:30:00.000Z"
  }
}
3) Get Reminders for Date
Method & Endpoint: GET <https://api.bit-tool.com/api/calendar/reminders?date={YYYY-MM-DD}>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (loadForMonth / selectDate)
Example Input URL: GET <https://api.bit-tool.com/api/calendar/reminders?date=2026-12-03>
Example Output (200 OK):
json
{
  "success": true,
  "data": [
    {
      "id": "rem_55",
      "title": "Pay Electricity Bill",
      "date": "2026-12-03",
      "time": "10:00 AM",
      "description": "",
      "isCompleted": false,
      "applicationName": "Bit Tool"
    }
  ]
}
4) Create Reminder
Method & Endpoint: POST <https://api.bit-tool.com/api/calendar/reminders>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (Save Reminder button in Calendar modal)
Example Input:
json
{
  "title": "Follow up with supplier",
  "date": "2026-12-03",
  "time": "10:00 AM",
  "description": "Confirm dispatch tracking ID"
}
Example Output (201 Created):
json
{
  "success": true,
  "data": {
    "id": "rem_56",
    "title": "Follow up with supplier",
    "date": "2026-12-03",
    "time": "10:00 AM",
    "description": "Confirm dispatch tracking ID",
    "isCompleted": false,
    "createdAt": "2026-12-03T08:35:00.000Z"
  }
}
5) Mark Reminder as Completed
Method & Endpoint: PUT <https://api.bit-tool.com/api/calendar/reminders/:id/complete>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (circle checkbox icon on reminder card)
Input: Path parameter id (e.g., rem_55), empty body.
Example Output (200 OK):
json
{
  "success": true,
  "data": {
    "id": "rem_55",
    "title": "Pay Electricity Bill",
    "date": "2026-12-03",
    "time": "10:00 AM",
    "description": "",
    "isCompleted": true
  }
}
6) Additional Calendar Endpoints in CalendarApiService (Module Only)
Operation Method & Endpoint Example Input Example Output Summary
Get Categories GET /categories (None) {"data": [{"id": "cat_1", "name": "Audit", "color": "#EF4444"}]}
Create Category POST /categories {"name": "Audit", "color": "#EF4444"} {"data": {"id": "cat_1", "name": "Audit", "color": "#EF4444"}}
Update Event PUT /events/:id {"title": "Updated Call", "location": "Zoom"} Updated CalendarEvent JSON
Delete Event DELETE /events/:id (None) {"success": true}
Update Reminder PUT /reminders/:id {"title": "Updated Reminder", "time": "11:30 AM"} Updated CalendarReminder JSON
Delete Reminder DELETE /reminders/:id (None) {"success": true}
Get Date Notes GET /notes?date=YYYY-MM-DD Query: date=2026-12-03 {"data": [{"id": "dn_1", "title": "Memo", "date": "2026-12-03", "content": "Text"}]}
Create Date Note POST /notes {"title": "Memo", "date": "2026-12-03", "content": "Text"} CalendarDateNote JSON
Update Date Note PUT /notes/:id {"title": "Edited", "content": "New text"} Updated CalendarDateNote JSON
Delete Date Note DELETE /notes/:id (None) {"success": true}
Global Search GET /search?query={term} Query: query=GST {"data": {"events": [...], "reminders": [...], "notes": [...]}}
4.4 Contacts API
Base URL: <https://api.bit-tool.com/api/contacts>
Provider / Service: bitToolContactsProvider → ContactsApiService
Implementation Analysis:
loadContacts() loops GET /get-all?offset=...&limit=100 until all pages are retrieved and deduplicated by id.
Searching in the Contacts drawer filters locally via ContactsState.filteredContacts (by fullName, email, role, company).
POST /add sends both structured fields (firstName, lastName, phone, company, role) and legacy compatibility keys (name, phonenumber). If company is empty in the UI modal, the UI defaults it to "CLIK BUSINESS".
7) Get All Contacts
Method & Endpoint: GET <https://api.bit-tool.com/api/contacts/get-all?offset={int}&limit={int}>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (initial load & refresh)
Example Input URL: GET <https://api.bit-tool.com/api/contacts/get-all?offset=0&limit=100>
Example Output (200 OK):
json
{
  "success": true,
  "count": 2,
  "data": [
    {
      "id": "cnt_201",
      "firstName": "Kamesh",
      "lastName": "R",
      "email": "itsokletssee123@bnxmail.com",
      "phone": "+91 9876543210",
      "company": "CLIK BUSINESS",
      "role": "Colleague",
      "notes": "",
      "department": "",
      "location": "",
      "photoUrl": "",
      "applicationName": "Bit Tool",
      "isFavorite": false,
      "isBlocked": false,
      "createdAt": "2026-11-20T10:15:00.000Z"
    }
  ]
}
8) Create Contact
Method & Endpoint: POST <https://api.bit-tool.com/api/contacts/add>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (Save Contact button in Contacts modal)
Example Input:
json
{
  "firstName": "Vikram",
  "lastName": "Sharma",
  "email": "<vikram@cliks.com>",
  "phone": "+91 9876543210",
  "company": "CLIK BUSINESS",
  "role": "Finance Lead",
  "name": "Vikram Sharma",
  "phonenumber": "+91 9876543210"
}
Example Output (201 Created):
json
{
  "success": true,
  "data": {
    "id": "cnt_202",
    "firstName": "Vikram",
    "lastName": "Sharma",
    "email": "<vikram@cliks.com>",
    "phone": "+91 9876543210",
    "company": "CLIK BUSINESS",
    "role": "Finance Lead",
    "applicationName": "Bit Tool",
    "createdAt": "2026-12-03T10:10:00.000Z"
  }
}
9) Delete Contact
Method & Endpoint: DELETE <https://api.bit-tool.com/api/contacts/delete/:id>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (delete button on contact row)
Input: Path parameter id (e.g., cnt_202).
Example Output (200 OK):
json
{
  "success": true,
  "message": "Contact deleted successfully"
}
10) Additional Contacts Endpoints in ContactsApiService (Module Only)
Operation Method & Endpoint Example Input Example Output Summary
Get Paginated Contacts GET /get?page=1&limit=20&search=Vikram Query params page, limit, search {"data": [...], "count": 1, "page": 1, "limit": 20}
Get Contact by ID GET /get/:id Path param id {"data": { /*ContactModel */ }}
Update Contact PUT /update/:id {"phone": "+91 9999999999", "role": "CFO"} {"data": { /* Updated ContactModel*/ }}
4.5 Notes API
Base URL: <https://api.bit-tool.com/api/notes>
Provider / Service: bitToolNotesProvider → NotesApiService
Implementation Analysis:
loadNotes() calls GET <https://api.bit-tool.com/api/notes?allApps=true>.
Creating a note from either the Notes panel or the Calendar modal's Note tab triggers POST /create with applicationName: "Cliks Business" and default color "#FEF3C7" if omitted.
11) Get All Notes
Method & Endpoint: GET <https://api.bit-tool.com/api/notes?allApps=true>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (panel init & refresh)
Example Input URL: GET <https://api.bit-tool.com/api/notes?allApps=true>
Example Output (200 OK):
json
{
  "success": true,
  "data": [
    {
      "id": "note_301",
      "userEmail": "ravinew2004@bnxmail.com",
      "applicationName": "Cliks Business",
      "title": "Q4 Tax Audit",
      "content": "Review GSTR-9 annual filing before deadline",
      "isPinned": true,
      "color": "#FEF3C7",
      "isArchived": false,
      "items": [],
      "tags": [],
      "createdAt": "2026-12-01T09:00:00.000Z",
      "updatedAt": "2026-12-02T14:20:00.000Z"
    }
  ]
}
12) Create Note
Method & Endpoint: POST <https://api.bit-tool.com/api/notes/create>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (Save Note button in Notes modal and Calendar modal)
Example Input:
json
{
  "title": "Commercial Office Rent",
  "content": "Due on 1st of every month - Rs 45,000",
  "color": "#FEF3C7",
  "isPinned": true,
  "applicationName": "Cliks Business"
}
Example Output (201 Created):
json
{
  "success": true,
  "data": {
    "id": "note_302",
    "userEmail": "<ravinew2004@bnxmail.com>",
    "applicationName": "Cliks Business",
    "title": "Commercial Office Rent",
    "content": "Due on 1st of every month - Rs 45,000",
    "isPinned": true,
    "color": "#FEF3C7",
    "isArchived": false,
    "createdAt": "2026-12-03T10:15:00.000Z"
  }
}
13) Update Note
Method & Endpoint: PUT <https://api.bit-tool.com/api/notes/update/:id>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (edit note dialog)
Example Input:
json
{
  "title": "Commercial Office Rent (Paid)",
  "content": "Transfer completed via NEFT",
  "color": "#A7F3D0",
  "isPinned": false
}
Example Output (200 OK):
json
{
  "success": true,
  "data": {
    "id": "note_302",
    "title": "Commercial Office Rent (Paid)",
    "content": "Transfer completed via NEFT",
    "color": "#A7F3D0",
    "isPinned": false,
    "isArchived": false,
    "updatedAt": "2026-12-03T10:20:00.000Z"
  }
}
14) Delete Note
Method & Endpoint: DELETE <https://api.bit-tool.com/api/notes/delete/:id>
Auth: `Authorization: Bearer <token>`
Active in UI: Yes (delete icon on note card)
Input: Path parameter id (e.g., note_302).
Example Output (200 OK):
json
{
  "success": true,
  "message": "Note deleted successfully"
}
15) Get Single Note by ID (Module Only)
Method & Endpoint: GET <https://api.bit-tool.com/api/notes/:id>
Auth: `Authorization: Bearer <token>`
Example Output (200 OK): Same single-note data object shown above.
4.6 Weather & Geocoding API (Public Third-Party)
Base URLs:
Weather Forecast: <https://api.open-meteo.com/v1>
Reverse Geocoding: <https://api.bigdatacloud.net/data>
Provider / Service: bitToolCityWeatherProvider / bitToolWeatherProvider → WeatherApiService
Implementation Analysis:
The right-side Weather panel supports 7 preset cities (Tiruvallur, Chennai, Bengaluru, Mumbai, Delhi, London, New York), mapping each city locally to its latitude/longitude and calling Open-Meteo.
Note: Because requests go through BitToolApiClient, an Authorization header may be attached if a token exists, though the public API does not require authentication. If offline or errored, bitToolCityWeatherProvider synthesizes a local 7-day/12-hour fallback model.
16) Get Weather Forecast
Method & Endpoint: GET <https://api.open-meteo.com/v1/forecast>
Auth: None required
Active in UI: Yes
Example Input URL:
text
GET <https://api.open-meteo.com/v1/forecast?latitude=13.1439&longitude=79.9079&daily=weathercode,temperature_2m_max,temperature_2m_min&hourly=temperature_2m&current=temperature_2m,is_day,relative_humidity_2m,wind_speed_10m&timezone=auto>
Example Output (200 OK):
json
{
  "latitude": 13.125,
  "longitude": 79.875,
  "timezone": "Asia/Kolkata",
  "current": {
    "time": "2026-12-03T15:30",
    "temperature_2m": 30.8,
    "is_day": 1,
    "weathercode": 2,
    "relative_humidity_2m": 66,
    "wind_speed_10m": 8.4
  },
  "hourly": {
    "time": ["2026-12-03T00:00", "2026-12-03T01:00"],
    "temperature_2m": [25.4, 24.9]
  },
  "daily": {
    "time": ["2026-12-03", "2026-12-04"],
    "weathercode": [2, 61],
    "temperature_2m_max": [31.5, 29.8],
    "temperature_2m_min": [23.1, 22.8]
  }
}
17) Reverse Geocoding (Module Only)
Method & Endpoint: GET <https://api.bigdatacloud.net/data/reverse-geocode-client>
Auth: None required
Example Input URL:
text
GET <https://api.bigdatacloud.net/data/reverse-geocode-client?latitude=13.1439&longitude=79.9079&localityLanguage=en>
Example Output (200 OK):
json
{
  "latitude": 13.1439,
  "longitude": 79.9079,
  "city": "Tiruvallur",
  "locality": "Tiruvallur",
  "principalSubdivision": "Tamil Nadu",
  "countryName": "India"
}

1. Additional Module APIs Present in bit_tool_provider.dart (Not Wired as Dedicated Right-Rail Panels)

While not directly triggered by a button on MacOSRightUtilityRail, bitToolApiModuleProvider and bit_tool_provider.dart expose two more API services that are part of the Bit Tool module package:

5.1 Notifications API
Base URL: <https://api.bit-tool.com/api>
Provider / Service: bitToolNotificationsProvider → NotificationsApiService
Auth: `Authorization: Bearer <token>`
Endpoint Description Example Input Example Output (200 OK)
GET /notifications Fetch user notifications (None) {"data": [{"id": "notif-1", "title": "Tax Compliance Update", "message": "GSTR-3B due in 3 days", "isRead": false, "type": "tax", "createdAt": "2026-12-03T09:00:00.000Z"}]}
PUT /notifications/:id/read Mark single notification read (Empty body) {"success": true, "message": "Marked as read"}
PUT /notifications/read-all Mark all notifications read (Empty body) {"success": true, "message": "All marked as read"}
5.2 Currency Exchange API (Public Third-Party)
Base URL: <https://api.frankfurter.dev/v2>
Provider / Service: bitToolCurrencyRateProvider → CurrencyRateService (cached in-memory for 30 minutes)
Auth: None required
Endpoint Description Example Input URL Example Output (200 OK)
GET /currencies Supported currency codes <https://api.frankfurter.dev/v2/currencies> {"USD": "United States Dollar", "INR": "Indian Rupee", "EUR": "Euro"}
GET /rates Live exchange rate <https://api.frankfurter.dev/v2/rates?base=USD&quotes=INR> {"amount": 1.0, "base": "USD", "date": "2026-12-03", "rates": {"INR": 84.65}}
