# CarbonIQ

Industrial carbon intelligence workspace for factory administrators,
sustainability managers and department managers. The application uses existing
operational records and manual entry. It does not ingest electricity bills or
require sensors.

## Components

- `carbon_lens/` Flutter Material 3 web and Android application
- `backend/` Dart Frog routes, shared REST handler, PostgreSQL repository and
  standalone container listener
- `ml_service/` authenticated Python forecasting, anomaly screening and
  portfolio optimisation API
- `docs/architecture.md` accounting boundaries, source references and limitations

## Local deployment

Install Docker and Docker Compose. Copy `.env.example` to `.env` and replace
every placeholder with unique secrets. Ensure the password in DATABASE_URL
matches POSTGRES_PASSWORD and URL-encode special characters. Then run

```sh
docker compose up --build -d
```

The API listens on http://127.0.0.1:8080. The bootstrap administrator is created
on first startup using BOOTSTRAP_EMAIL and BOOTSTRAP_PASSWORD. Remove the
bootstrap password from the running environment after provisioning.

Install Flutter and run

```sh
cd carbon_lens
flutter pub get
flutter run -d chrome --web-port 8081 --dart-define=CARBON_API=http://localhost:8080
```

For Android use the API host's LAN address or 10.0.2.2 on the Android emulator.
Set ALLOWED_ORIGINS to the exact web origin. Android cleartext is enabled for
local development. Use HTTPS and disable cleartext for production builds.

## Production hosting

Build the API and ML container images from their respective Dockerfiles.
Provision managed PostgreSQL with TLS, backups and restricted networking.
Configure DATABASE_URL using the provider's TLS connection string, JWT_SECRET
and ML_SECRET using a secret manager. Deploy the ML service on a private network
with TLS and set ML_URL to its HTTPS address. Deploy the API behind an HTTPS
reverse proxy with request size limits, rate limiting, monitoring and backups.
The Docker Compose internal HTTP exception is intended for local use only.

Build the separate Flutter web artifact with
`flutter build web --dart-define=CARBON_API=https://YOUR_API_HOST` and host
`build/web` on a static web host. Configure ALLOWED_ORIGINS to its HTTPS origin.
Build Android with the same API define. The Dart Frog routes in `backend/routes`
use the same handler as the container listener and can be deployed with the
Dart Frog CLI. Database schema is initialised at startup from db/schema.sql.

## Data entry

Sign in as the administrator, provision users and register applicable factors
for site-specific processes, transport and waste. Built-in factors cover
stationary fuel energy in GJ, clinker calcination and R-134a leakage. Enter
documented conversions where source records use different units. Capture
production as a separate record with a consistent unit. Operational records
can store machine hours, raw materials, maintenance, vehicle types and loads
in the optional JSON details field. These records do not themselves create
emissions.

CSV and XLSX imports use the first sheet and the headers in
`docs/import-template.csv`. Each row is reviewed before import. PDF text
extraction uses Poppler and image OCR uses Tesseract. Both are installed in
the API container. Scanned PDFs should be converted to images first.
Original uploads are stored with SHA-256 hashes and attached to reviewed
activities. The extraction suggestions require human confirmation.

## Reporting and limitations

The dashboard shows actual stored records and starts empty. Forecasting
requires eight contiguous months of observations. The Python service reports
insufficient history when this requirement is unmet. Recommendations are
screening suggestions. Cost, savings and reduction assumptions come from
site-specific user input. Project comparisons and optimisation use those inputs.

MRV reports require production and emissions records for comparable periods.
They record assumptions, factor versions and evidence hashes. Carbon-credit
screening identifies potential BEE methodology matches and missing documents.
External review status is recorded manually. CarbonIQ does not independently
verify reductions or issue credits.

Before production use, complete security testing, independent accounting
review, data retention policies, database privilege separation and
organisation-specific factor approval. The application has no public cloud
deployment or live industrial integration configured.

