# CarbonIQ architecture
Flutter Web / Android -> HTTPS Dart Frog API -> PostgreSQL
                                   -> authenticated Python ML service

The Dart Frog routes and standalone shelf listener share the same CarbonApi.
JWTs are verified and user roles reloaded from PostgreSQL for each request.
Factory boundaries apply to all queries. Department users are restricted to
their assigned department. Administrators provision users and factors.

Activities store immutable calculation snapshots, including gas factors,
GWP version, source, unit, data quality, assumptions and evidence IDs.
Documents retain original bytes and SHA-256 hashes. Reports snapshot activities
and evidence hashes. Audit events are appended by the application. Production
deployments should grant the application an insert-only audit role and use
external tamper-evident retention and backups.

## Accounting
The built-in IPCC stationary manufacturing factors require GJ on a net
calorific basis. Convert fuel volumes using documented site-specific density
and net calorific values before entry. Mobile combustion requires a suitable
separate factor. Never apply stationary factors to vehicle fuel. The clinker
factor is a Tier 1 default and includes kiln dust correction. R-134a requires
mass leaked. Other processes, transport and waste require an administrator
registered applicable factor with gas-specific values and sources.
Scope 1 covers owned or controlled sources. Third-party transport and waste
can be Scope 3 when appropriate to the inventory boundary. Scope 2 is omitted.
CO2 is reported separately from CO2e. Production is a denominator and carries
no emissions by itself. Avoid double counting fuel and distance estimates.

Sources
- [IPCC stationary combustion](https://www.ipcc-nggip.iges.or.jp/public/2006gl/pdf/2_Volume2/V2_2_Ch2_Stationary_Combustion.pdf)
- [IPCC mineral industry](https://www.ipcc-nggip.iges.or.jp/public/2006gl/pdf/3_Volume3/V3_2_Ch2_Mineral_Industry.pdf)
- [IPCC AR5 GWP100](https://www.ipcc.ch/site/assets/uploads/2018/02/WG1AR5_Chapter08_FINAL.pdf)
- [BEE approved offset methodologies](https://beeindia.gov.in/view_content.php?lid=571)

## Analysis
The ML service uses lagged Random Forest forecasts, XGBoost for longer
histories and Isolation Forest screening. It requires eight contiguous
observed months and reports a two-month holdout MAE. Missing months are not
zero-filled. Fuel series retain their units. Forecasts and anomalies require
review. The recommendation rules rank recorded sources and suggest
investigations. Site-specific costs, reductions and savings must be supplied
by the user. The portfolio optimiser enumerates up to 16 independent projects.

## MRV and credits
Reports compare non-overlapping periods using baseline emissions per unit
multiplied by actual production. This assumes proportional emissions and
requires comparable boundaries and operating conditions. Document hashes
support traceability. No report is independently verified by the application.
Credit screening matches candidate Indian methodologies only. Additionality,
eligibility, monitoring, validation and verification remain necessary.

