# Healthcare ICU Analytics (MIMIC-IV)

## Project Overview

This portfolio project uses the [MIMIC-IV Clinical Database Demo (v2.2)](https://physionet.org), a small, de-identified sample, to explore operational data quality, resource use, and estimated costs in an ICU setting.

The goal of this project is to demonstrate a practical data analysis workflow: profiling and cleaning the data, defining transparent calculation rules, checking unit compatibility, building KPIs, and validating the results before reporting them.

In Intensive Care Units (ICUs), nutritional therapy directly impacts patient recovery, infection rates, length of stay, and hospital budgets. Yet on the clinical floor, everyday interruptions—such as imaging exams, surgeries, routine bedside care, or gastrointestinal intolerance—often prevent critically ill patients from receiving their prescribed calories and protein, while creating avoidable formula waste.

Drawing on **10 years of clinical healthcare experience**, I built this end-to-end SQL Server and Power BI analytics project to answer three practical questions:

1. **Clinical Adequacy:** How many ICU stays began enteral nutrition (a liquid diet delivered via feeding tube directly into the stomach or small intestine when eating safely is not possible) within 48 hours, and how did estimated delivery compare with the selected calorie and protein targets?
2. **Operational Patterns:** Which shift had the longest recorded gap between an infusion ending and the next one starting? How did feeding timing relate to ICU length of stay in this cohort?
3. **Financial & Sanitary Waste:** How much does nutritional therapy cost across care units and diagnoses, and how much formula is discarded due to early pump stops or the 24-hour open-bag expiration rule?

---

## Key Findings from the Dataset

The SQL analytical views and Power BI report summarize **37 ICU stays with nutrition records** from the MIMIC-IV Demo cohort. In this small sample, they show the following patterns:

* **Feeding timing and length of stay:** Among the **32 stays with a valid first enteral feeding time** (16 in each group), stays with enteral nutrition started within 48 hours averaged **6.3 ICU days**; later starts averaged **10.4 days**. This is a descriptive comparison and does not show that feeding timing caused the difference.
* **Estimated nutritional adequacy:** The report shows average delivery at **34.7% of the calorie target** and **31.0% of the protein target**. **26 of 37 stays (70.3%)** were below 50% of the calorie target.
* **Estimated nutrition spend:** The SQL validation shows **$5,399.42** in infused nutrition and **$1,324.90** in estimated discarded nutrition, equal to **19.7%** of combined spend. These are modeled costs, not actual hospital charges.

---

## Clinical Business Rules Applied

To reflect real ICU practice, the data cleaning and transformation pipeline (`04_data_cleaning.sql`) translates clinical governance standards—primarily the **ASPEN (American Society for Parenteral and Enteral Nutrition)** critical care guidelines—into SQL business rules:

* **Early Enteral Nutrition Window (`<= 48h` ASPEN Protocol):** According to ASPEN guidelines, initiating enteral feeding within 24–48 hours of ICU admission helps preserve gut integrity and reduce the risk of hospital-acquired infections, malnutrition, and prolonged length of stay.
* **24-Hour Prescription & Hang-Time Rule (`statusdescription <> 'Rewritten'`):** In ICU electronic health records (MetaVision), enteral prescriptions are valid for 24 hours and are frequently rewritten during daily renewals, clinical adjustments, or exam fasting edits. Excluding `Rewritten` rows prevents double-counting canceled orders, while open enteral bags expire after 24 hours for infection control. Discarded volume and cost are estimated only when administered and total bag amounts share the same unit of measurement (records with mismatched units, such as grams vs. mL, are excluded).
* **Separating Liquid Feeds (`mL`) from Protein Modules (`grams`):** Powdered protein supplements (e.g., *Beneprotein*, `itemid = 225970`) are logged in grams rather than mL. Separating them keeps fluid totals accurate and avoids false fasting-gap calculations on continuous enteral pumps.
* **Formula-Specific Nutritional & Cost Densities:** Calories (`0.70–3.57 kcal/mL or g`), protein (`0.040–0.857 g/mL or g`), and modeled unit costs (`$0.016–$0.260`) are mapped by `itemid` across standard, high-calorie, high-protein/specialized, and parenteral formulas.
* **ASPEN Caloric/Protein Targets & Obesity Precaution:** Delivery is benchmarked against standard ASPEN critical care references (**25 kcal/kg/day** and **1.3 g protein/kg/day**, with `>= 80%` considered adequate). Patients weighing **>= 100 kg** are flagged (`is_obesity_flag`) to account for adjusted body weight protocols and prevent overfeeding.
* **ICD Diagnosis Grouping:** Diagnoses per hospital admission (`hadm_id`) are aggregated to flag **Sepsis/Septicemia** (`038%`, `A40%`, `A41%`, `R65.2`), **Malnutrition** (`260–263`, `E40–E46`), **Catheter Infections**, and **Acute Respiratory Failure** for exploratory subgroup analysis.

---

## Data Modeling & Architecture

The raw data is staged as `VARCHAR` to prevent load failures, audited for type safety and clinical anomalies, and transformed into a Star Schema (`clean_icustays` as the central stay table surrounded by `clean_patients`, `clean_diagnoses`, and `clean_nutrition_infusions`), supported by five pre-aggregated SQL views.

<!-- PRINT 4: Salve a imagem do modelo estrela em docs/04_data_model.png -->
![Star Schema Data Model](docs/04_data_model.png)

---

## Dashboard Preview

### 1. Executive & Cost Overview
*Total nutrition spend, cost per ICU day, and sanitary discard breakdown by ICU unit.*

<!-- PRINT 1: Salve a imagem da página 1 em docs/01_executive_cost.png -->
![Executive and cost overview](docs/01_executive_cost.png)

### 2. Clinical Adequacy & Workflow Bottlenecks
*Early (`< 48h`) vs. late feeding impact on length of stay, caloric/protein target attainment, and shift fasting delays.*

<!-- PRINT 2: Salve a imagem da página 2 em docs/02_clinical_adequacy.png -->
![Clinical adequacy and workflow bottlenecks](docs/02_clinical_adequacy.png)

### 3. Clinical Complexity, Feeding Interruptions & Pharmacoeconomics
*Sepsis burden, high-cost ICU diagnoses, bed-days, and readmission resource intensity.*

<!-- PRINT 3: Salve a imagem da página 3 em docs/03_clinical_complexity.png -->
![Clinical complexity and pharmacoeconomics](docs/03_clinical_complexity.png)

---

## Scope and Limitations

* **Demo Sample:** The cohort is small and comes from a de-identified demonstration dataset (`MIMIC-IV Demo v2.2`).
* **Modeled Costs:** Nutrition costs are modeled using unit rates defined in the SQL script, not actual hospital billing expenses.
* **Unit Compatibility in Discard Estimates:** Estimated discard excludes records where measurement units do not allow a valid comparison (e.g., grams vs. mL). Actual discard may have occurred even when the project cannot estimate it.
* **Simplified Nutritional Benchmarks:** Calorie and protein targets are simplified analytical references and do not represent an individualized clinical assessment.
* **Observational Comparison:** The comparison between early (`< 48h`) and late (`>= 48h`) feeding is strictly descriptive and does not establish cause and effect.
* **Data Reconciliation:** All stay counts, adequacy metrics, feeding-timing groups, length-of-stay averages, and cost totals were validated against the SQL views using `06_validation_checks.sql`. CSV exports are omitted; running the SQL scripts reproduces all reported figures.

---

## Data Source & Privacy

* **Dataset:** [MIMIC-IV Clinical Database Demo (v2.2)](https://physionet.org) via PhysioNet (open-access, de-identified ICU dataset).
* **Date Shifting Note:** MIMIC-IV dates are shifted into the future to protect patient privacy while preserving exact time intervals within each patient. Refer to the `anchor_year_group` column for the real 3-year admission window.
* **Data Governance:** Raw CSV files are excluded from this repository via `.gitignore`. To reproduce the database locally, download the demo CSVs from PhysioNet into `raw_data/` and update the file paths in `sql/01_ingest_raw.sql`.

---

## Repository Structure

```text
healthcare-icu-analytics/
├── dashboard/                    # Power BI report (.pbix)
├── docs/                         # Data model diagram & dashboard screenshots
│   ├── 01_executive_cost.png
│   ├── 02_clinical_adequacy.png
│   ├── 03_clinical_complexity.png
│   └── 04_data_model.png
├── raw_data/                     # Local MIMIC-IV CSV files (ignored by Git)
├── sql/
│   ├── 01_ingest_raw.sql         # Creates database and loads raw CSVs as VARCHAR (ELT staging)
│   ├── 02_data_profiling.sql     # Technical audit: row counts, granularity, type casting, nulls & outliers
│   ├── 03_eda_quality.sql        # Clinical & financial exploration across formulas, shifts, targets & readmissions
│   ├── 04_data_cleaning.sql      # Builds typed dimensional/fact tables with clinical & cost business rules
│   ├── 05_kpis.sql               # Creates 5 business-ready SQL views for Power BI reporting
│   └── 06_validation_checks.sql  # Validation queries for key counts and dashboard figures
├── .gitignore                    # Excludes raw PhysioNet CSV files from version control
├── README.md                     # Project documentation (English)
├── README.it.md                  # Project documentation (Italian)
└── README.pt.md                  # Project documentation (Portuguese)
```

---

## How to Run Locally

1. Download the MIMIC-IV Clinical Database Demo (v2.2) CSV files from PhysioNet into the raw_data/ folder.
2. Open SQL Server Management Studio (SSMS) or VS Code with the MSSQL extension.
3. Update the local CSV file paths in sql/01_ingest_raw.sql and execute scripts 01 through 05 in numerical order.
4. Run sql/06_validation_checks.sql to verify the main counts and figures reported in the dashboard.
5. Connect Power BI Desktop to the Healthcare_ICU_Analytics database (clean_* tables and analytical views) to explore or refresh the report.