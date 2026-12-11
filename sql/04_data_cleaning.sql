-- Data Cleaning & Business Rules
-- Convert raw VARCHAR tables into typed clean tables and apply clinical rules
-- (readmissions, ICD-9/10 diagnosis flags, 24h bag discard, caloric/protein densities, and costs).
USE Healthcare_ICU_Analytics;


GO
-- Drop clean tables in dependency order so the script can be re-run safely
DROP TABLE IF EXISTS clean_nutrition_infusions;

DROP TABLE IF EXISTS clean_diagnoses;

DROP TABLE IF EXISTS clean_icustays;

DROP TABLE IF EXISTS clean_patients;


GO
-- 1. Clean Patients Dimension
-- Standardizing IDs, gender, age, and flagging elderly patients (>= 65 years)
CREATE TABLE clean_patients (
    subject_id        INT          PRIMARY KEY,
    gender            VARCHAR (10) NOT NULL,
    anchor_age        INT          NOT NULL,
    anchor_year_group VARCHAR (50) NOT NULL,
    dod               DATE         NULL,
    is_elderly        BIT          NOT NULL
);

INSERT INTO clean_patients (
    subject_id,
    gender,
    anchor_age,
    anchor_year_group,
    dod,
    is_elderly
)
SELECT TRY_CAST (subject_id AS INT),
       UPPER(TRIM(gender)),
       TRY_CAST (anchor_age AS INT),
       TRIM(anchor_year_group),
       TRY_CAST (dod AS DATE),
       CASE WHEN TRY_CAST (anchor_age AS INT) >= 65 THEN 1 ELSE 0 END
FROM   raw_patients
WHERE  TRY_CAST (subject_id AS INT) IS NOT NULL;


GO
-- 2. Clean ICU Stays Dimension
-- Tracking ICU mortality and numbering stays per patient (stay_number > 1 = ICU readmission)
CREATE TABLE clean_icustays (
    stay_id        INT            PRIMARY KEY,
    subject_id     INT            NOT NULL FOREIGN KEY REFERENCES clean_patients (subject_id),
    hadm_id        INT            NOT NULL,
    stay_number    INT            NOT NULL,
    is_readmission BIT            NOT NULL,
    first_careunit VARCHAR (100)  NOT NULL,
    last_careunit  VARCHAR (100)  NOT NULL,
    intime         DATETIME2      NOT NULL,
    outtime        DATETIME2      NOT NULL,
    los_days       DECIMAL (6, 2) NOT NULL,
    died_in_icu    BIT            NOT NULL
);

WITH ranked_stays
AS   (SELECT TRY_CAST (icu.stay_id AS INT) AS stay_id,
             TRY_CAST (icu.subject_id AS INT) AS subject_id,
             TRY_CAST (icu.hadm_id AS INT) AS hadm_id,
             ROW_NUMBER() OVER (PARTITION BY TRY_CAST (icu.subject_id AS INT) ORDER BY TRY_CAST (icu.intime AS DATETIME2)) AS stay_number,
             TRIM(icu.first_careunit) AS first_careunit,
             TRIM(icu.last_careunit) AS last_careunit,
             TRY_CAST (icu.intime AS DATETIME2) AS intime,
             TRY_CAST (icu.outtime AS DATETIME2) AS outtime,
             TRY_CAST (icu.los AS DECIMAL (6, 2)) AS los_days,
             CASE WHEN p.dod IS NOT NULL
                       AND p.dod >= CAST (TRY_CAST (icu.intime AS DATETIME2) AS DATE)
                       AND p.dod <= CAST (TRY_CAST (icu.outtime AS DATETIME2) AS DATE) THEN 1 ELSE 0 END AS died_in_icu
      FROM   raw_icustays AS icu
             INNER JOIN
             clean_patients AS p
             ON TRY_CAST (icu.subject_id AS INT) = p.subject_id
      WHERE  TRY_CAST (icu.stay_id AS INT) IS NOT NULL
             AND TRY_CAST (icu.los AS DECIMAL (6, 2)) > 0)
INSERT INTO clean_icustays (
    stay_id,
    subject_id,
    hadm_id,
    stay_number,
    is_readmission,
    first_careunit,
    last_careunit,
    intime,
    outtime,
    los_days,
    died_in_icu
)
SELECT stay_id,
       subject_id,
       hadm_id,
       stay_number,
       CASE WHEN stay_number > 1 THEN 1 ELSE 0 END,
       first_careunit,
       last_careunit,
       intime,
       outtime,
       los_days,
       died_in_icu
FROM   ranked_stays;


GO
/* 3. Clean Diagnoses Summary (One row per hospital admission)
   Why we group all diagnoses per admission (hadm_id):
   EDA showed that during 2011-2016 (ICD-9 to ICD-10 transition), Septicemia was often
   recorded under ICD-9 '038%' as a secondary diagnosis (seq_num > 1). Grouping by hadm_id
   ensures we don't miss patients with Sepsis, Malnutrition, or Catheter Infections. */
CREATE TABLE clean_diagnoses (
    hadm_id               INT           PRIMARY KEY,
    subject_id            INT           NOT NULL FOREIGN KEY REFERENCES clean_patients (subject_id),
    primary_diagnosis     VARCHAR (255) NULL,
    total_diagnoses_count INT           NOT NULL,
    has_malnutrition      BIT           NOT NULL,
    has_sepsis            BIT           NOT NULL,
    has_catheter_inf      BIT           NOT NULL,
    has_resp_failure      BIT           NOT NULL
);

INSERT INTO clean_diagnoses (
    hadm_id,
    subject_id,
    primary_diagnosis,
    total_diagnoses_count,
    has_malnutrition,
    has_sepsis,
    has_catheter_inf,
    has_resp_failure
)
SELECT   TRY_CAST (dx.hadm_id AS INT) AS hadm_id,
         MAX(TRY_CAST (dx.subject_id AS INT)) AS subject_id,
         MAX(CASE WHEN TRIM(dx.seq_num) = '1' THEN TRIM(d_icd.long_title) END) AS primary_diagnosis,
         COUNT(dx.icd_code) AS total_diagnoses_count,
         MAX(CASE WHEN TRIM(dx.icd_code) LIKE 'E40%'
                       OR TRIM(dx.icd_code) LIKE 'E41%'
                       OR TRIM(dx.icd_code) LIKE 'E42%'
                       OR TRIM(dx.icd_code) LIKE 'E43%'
                       OR TRIM(dx.icd_code) LIKE 'E44%'
                       OR TRIM(dx.icd_code) LIKE 'E45%'
                       OR TRIM(dx.icd_code) LIKE 'E46%'
                       OR TRIM(dx.icd_code) LIKE '260%'
                       OR TRIM(dx.icd_code) LIKE '261%'
                       OR TRIM(dx.icd_code) LIKE '262%'
                       OR TRIM(dx.icd_code) LIKE '263%' THEN 1 ELSE 0 END) AS has_malnutrition,
         MAX(CASE WHEN TRIM(dx.icd_code) LIKE '038%'
                       OR TRIM(dx.icd_code) LIKE 'A40%'
                       OR TRIM(dx.icd_code) LIKE 'A41%'
                       OR TRIM(dx.icd_code) LIKE 'R652%'
                       OR TRIM(dx.icd_code) IN ('99591', '99592', '78552') THEN 1 ELSE 0 END) AS has_sepsis,
         MAX(CASE WHEN TRIM(dx.icd_code) LIKE 'T8021%'
                       OR TRIM(dx.icd_code) LIKE '99931%'
                       OR TRIM(dx.icd_code) LIKE '99932%' THEN 1 ELSE 0 END) AS has_catheter_inf,
         MAX(CASE WHEN TRIM(dx.icd_code) LIKE 'J96%'
                       OR TRIM(dx.icd_code) IN ('51881', '51882', '51884') THEN 1 ELSE 0 END) AS has_resp_failure
FROM     raw_diagnoses_icd AS dx
         INNER JOIN
         clean_patients AS p
         ON TRY_CAST (dx.subject_id AS INT) = p.subject_id
         LEFT OUTER JOIN
         raw_d_icd_diagnoses AS d_icd
         ON TRIM(dx.icd_code) = TRIM(d_icd.icd_code)
            AND TRIM(dx.icd_version) = TRIM(d_icd.icd_version)
WHERE    TRY_CAST (dx.hadm_id AS INT) IS NOT NULL
GROUP BY TRY_CAST (dx.hadm_id AS INT);

-- 4. Clean Nutrition Infusions Fact Table
-- Clinical & Operational Rules:
-- 1) Exclude 'Rewritten' orders (24h renewals, clinical intolerance, or exam fasting edits) to prevent double-counting.
-- 2) Separate continuous liquid enteral feeds (mL) from protein powder modules (g) when measuring pump downtime.
-- 3) Estimate discarded amount only when administered and bag units match; apply the stop/24-hour rule to those comparable quantities.
-- 4) Flag patients >= 100 kg (obesity precaution: clinicians must avoid overfeeding using actual body weight).
CREATE TABLE clean_nutrition_infusions (
    infusion_id         INT             IDENTITY (1, 1) PRIMARY KEY,
    stay_id             INT             NOT NULL FOREIGN KEY REFERENCES clean_icustays (stay_id),
    subject_id          INT             NOT NULL,
    itemid              INT             NOT NULL,
    order_id            INT             NULL,
    link_order_id       INT             NULL,
    nutrition_route     VARCHAR (20)    NOT NULL,
    diet_tier           VARCHAR (50)    NOT NULL,
    formula_name        VARCHAR (255)   NOT NULL,
    start_time          DATETIME2       NOT NULL,
    end_time            DATETIME2       NOT NULL,
    duration_hours      DECIMAL (6, 2)  NOT NULL,
    downtime_after_hrs  DECIMAL (6, 2)  NULL,
    amount_infused      DECIMAL (10, 2) NOT NULL,
    amount_discarded    DECIMAL (10, 2) NOT NULL,
    uom                 VARCHAR (20)    NOT NULL,
    volume_ml           DECIMAL (10, 2) NOT NULL,
    status_desc         VARCHAR (50)    NOT NULL,
    clean_weight_kg     DECIMAL (5, 1)  NOT NULL,
    is_obesity_flag     BIT             NOT NULL,
    kcal_delivered      DECIMAL (10, 1) NOT NULL,
    protein_delivered_g DECIMAL (10, 1) NOT NULL,
    infused_cost_usd    DECIMAL (10, 2) NOT NULL,
    discarded_cost_usd  DECIMAL (10, 2) NOT NULL
);

WITH base_nutrition
AS   (SELECT TRY_CAST (ie.stay_id AS INT) AS stay_id,
             TRY_CAST (ie.subject_id AS INT) AS subject_id,
             TRY_CAST (ie.itemid AS INT) AS itemid,
             TRY_CAST (ie.orderid AS INT) AS order_id,
             TRY_CAST (ie.linkorderid AS INT) AS link_order_id,
             CASE WHEN di.itemid IN ('225916', '225917', '225920', '225947', '225948', '225969') THEN 'Parenteral' ELSE 'Enteral' END AS nutrition_route,
             CASE WHEN di.itemid IN ('225916', '225917', '225920', '225947', '225948', '225969') THEN 'Parenteral (TPN/PPN)' WHEN LOWER(TRIM(ie.amountuom)) <> 'ml' THEN 'Protein Module (g)' WHEN di.itemid IN ('228351', '229296', '228383', '225930', '225934', '229012') THEN 'Enteral - Specialized' ELSE 'Enteral - Standard' END AS diet_tier,
             TRIM(di.label) AS formula_name,
             TRY_CAST (ie.starttime AS DATETIME2) AS start_time,
             TRY_CAST (ie.endtime AS DATETIME2) AS end_time,
             ROUND(DATEDIFF(MINUTE, TRY_CAST (ie.starttime AS DATETIME2), TRY_CAST (ie.endtime AS DATETIME2)) / 60.0, 2) AS duration_hours,
             TRY_CAST (ie.amount AS DECIMAL (10, 2)) AS raw_amount,
             COALESCE (TRY_CAST (ie.totalamount AS DECIMAL (10, 2)), TRY_CAST (ie.amount AS DECIMAL (10, 2))) AS bag_amount,
             LOWER(TRIM(ie.amountuom)) AS uom,
             LOWER(TRIM(ie.totalamountuom)) AS totalamount_uom,
             TRIM(ie.statusdescription) AS status_desc,
             TRY_CAST (ie.patientweight AS DECIMAL (5, 1)) AS clean_weight_kg,
             -- Caloric density (kcal per mL or gram)
             CASE WHEN di.itemid = '225970' THEN 3.57 WHEN di.itemid IN ('229295', '229011', '225930', '229297', '228135', '229012') THEN 1.50 WHEN di.itemid IN ('229013', '229010') THEN 1.20 WHEN di.itemid IN ('225916', '225917') THEN 1.10 WHEN di.itemid = '225920' THEN 0.70 ELSE 1.00 END AS kcal_density,
             -- Protein density (g per mL or gram)
             CASE WHEN di.itemid = '225970' THEN 0.857 WHEN di.itemid = '228351' THEN 0.081 WHEN di.itemid IN ('229296', '228383', '225936', '229014', '225930', '229012') THEN 0.063 WHEN di.itemid IN ('229295', '229011', '229013', '229010', '229297', '228135', '227979') THEN 0.055 WHEN di.itemid IN ('225916', '225917') THEN 0.050 ELSE 0.040 END AS protein_density,
             -- Estimated unit cost in USD (per mL or gram)
             CASE WHEN di.itemid IN ('225916', '225917', '225920', '225947', '225948', '225969') THEN 0.080 WHEN di.itemid = '225970' THEN 0.260 WHEN di.itemid IN ('228351', '229296', '228383', '225930', '225934', '229012') THEN 0.035 WHEN di.itemid IN ('229295', '229011', '229013', '229010', '229297', '228135') THEN 0.022 ELSE 0.016 END AS cost_per_unit
      FROM   raw_inputevents AS ie
             INNER JOIN
             raw_d_items AS di
             ON ie.itemid = di.itemid
             INNER JOIN
             clean_icustays AS icu
             ON TRY_CAST (ie.stay_id AS INT) = icu.stay_id
      WHERE  di.category LIKE '%Nutrition%'
             AND TRY_CAST (ie.amount AS DECIMAL (10, 2)) > 0
             AND TRY_CAST (ie.patientweight AS DECIMAL (5, 1)) BETWEEN 35 AND 250
             AND TRIM(ie.statusdescription) <> 'Rewritten'),
     nutrition_seq
AS   (SELECT *,
             -- Measure gap to next infusion only on continuous liquid enteral feeds (mL)
             CASE WHEN nutrition_route = 'Enteral'
                       AND uom = 'ml' THEN LEAD(start_time) OVER (PARTITION BY stay_id, nutrition_route, uom ORDER BY start_time) ELSE NULL END AS next_start_time
      FROM   base_nutrition
      WHERE  start_time < end_time)
INSERT INTO clean_nutrition_infusions (
    stay_id,
    subject_id,
    itemid,
    order_id,
    link_order_id,
    nutrition_route,
    diet_tier,
    formula_name,
    start_time,
    end_time,
    duration_hours,
    downtime_after_hrs,
    amount_infused,
    amount_discarded,
    uom,
    volume_ml,
    status_desc,
    clean_weight_kg,
    is_obesity_flag,
    kcal_delivered,
    protein_delivered_g,
    infused_cost_usd,
    discarded_cost_usd
)
SELECT stay_id,
       subject_id,
       itemid,
       order_id,
       link_order_id,
       nutrition_route,
       diet_tier,
       formula_name,
       start_time,
       end_time,
       duration_hours,
       CASE WHEN next_start_time IS NOT NULL
                 AND next_start_time > end_time THEN ROUND(DATEDIFF(MINUTE, end_time, next_start_time) / 60.0, 2) ELSE NULL END,
       raw_amount,
       CASE
           WHEN uom = totalamount_uom AND bag_amount > raw_amount AND status_desc = 'Stopped'
               THEN bag_amount - raw_amount
           WHEN uom = totalamount_uom AND bag_amount > raw_amount AND duration_hours > 24
               THEN bag_amount - raw_amount
           ELSE 0
       END,
       uom,
       CASE WHEN uom = 'ml' THEN raw_amount ELSE 0 END,
       status_desc,
       clean_weight_kg,
       CASE WHEN clean_weight_kg >= 100.0 THEN 1 ELSE 0 END,
       raw_amount * kcal_density,
       raw_amount * protein_density,
       raw_amount * cost_per_unit,
       CASE
           WHEN uom = totalamount_uom AND bag_amount > raw_amount AND status_desc = 'Stopped'
               THEN (bag_amount - raw_amount) * cost_per_unit
           WHEN uom = totalamount_uom AND bag_amount > raw_amount AND duration_hours > 24
               THEN (bag_amount - raw_amount) * cost_per_unit
           ELSE 0
       END
FROM   nutrition_seq;
