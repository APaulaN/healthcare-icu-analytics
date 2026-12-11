-- Technical Data Profiling & Sanity Checks
-- Audit the raw VARCHAR tables before cleaning or analyzing.
-- Check row counts, table granularity (duplicates), safe type casting, 
-- missing clinical entries, outliers, orphan records, and timestamps.
USE Healthcare_ICU_Analytics;

       
GO
-- 1. Load Integrity: Check row counts across all raw tables
-- Making sure the CSV bulk insert loaded all files without cutting rows off.
SELECT 'raw_patients' AS table_name,
       COUNT(*) AS total_rows
FROM   raw_patients
UNION ALL
SELECT 'raw_icustays',
       COUNT(*)
FROM   raw_icustays
UNION ALL
SELECT 'raw_d_items',
       COUNT(*)
FROM   raw_d_items
UNION ALL
SELECT 'raw_inputevents',
       COUNT(*)
FROM   raw_inputevents
UNION ALL
SELECT 'raw_diagnoses_icd',
       COUNT(*)
FROM   raw_diagnoses_icd
UNION ALL
SELECT 'raw_d_icd_diagnoses',
       COUNT(*)
FROM   raw_d_icd_diagnoses;

-- 2. Granularity & Duplicate Check on Master Tables
-- A single patient (subject_id) can be readmitted to the ICU multiple times,
-- so raw_icustays should have unique stay_ids, while raw_patients has unique subject_ids.
SELECT COUNT(*) AS total_rows,
       COUNT(DISTINCT subject_id) AS unique_patients
FROM   raw_patients;

SELECT COUNT(*) AS total_rows,
       COUNT(DISTINCT stay_id) AS unique_icu_stays,
       COUNT(DISTINCT subject_id) AS unique_patients_in_icu
FROM   raw_icustays;

-- 3. Safe Type Casting Check (VARCHAR -> INT, FLOAT, DATETIME2) on Nutrition Events
-- Since everything was staged as VARCHAR, we test if any non-blank text breaks conversion.
-- Any result > 0 means there is dirty text in a numeric or date column.
SELECT SUM(CASE WHEN ie.subject_id IS NOT NULL
                     AND TRIM(ie.subject_id) <> ''
                     AND TRY_CAST (ie.subject_id AS INT) IS NULL THEN 1 ELSE 0 END) AS bad_subject_id,
       SUM(CASE WHEN ie.stay_id IS NOT NULL
                     AND TRIM(ie.stay_id) <> ''
                     AND TRY_CAST (ie.stay_id AS INT) IS NULL THEN 1 ELSE 0 END) AS bad_stay_id,
       SUM(CASE WHEN ie.amount IS NOT NULL
                     AND TRIM(ie.amount) <> ''
                     AND TRY_CAST (ie.amount AS FLOAT) IS NULL THEN 1 ELSE 0 END) AS bad_amount,
       SUM(CASE WHEN ie.patientweight IS NOT NULL
                     AND TRIM(ie.patientweight) <> ''
                     AND TRY_CAST (ie.patientweight AS FLOAT) IS NULL THEN 1 ELSE 0 END) AS bad_weight,
       SUM(CASE WHEN ie.starttime IS NOT NULL
                     AND TRIM(ie.starttime) <> ''
                     AND TRY_CAST (ie.starttime AS DATETIME2) IS NULL THEN 1 ELSE 0 END) AS bad_starttime,
       SUM(CASE WHEN ie.endtime IS NOT NULL
                     AND TRIM(ie.endtime) <> ''
                     AND TRY_CAST (ie.endtime AS DATETIME2) IS NULL THEN 1 ELSE 0 END) AS bad_endtime
FROM   raw_inputevents AS ie
       INNER JOIN
       raw_d_items AS di
       ON ie.itemid = di.itemid
WHERE  di.category LIKE '%Nutrition%';

-- 4. Missing or Blank Values in Nutrition Events
-- In a busy ICU, staff sometimes log the infusion volume but forget to record 
-- patient weight or total bag volume. We check how often this happens.
SELECT COUNT(*) AS total_nutrition_rows,
       SUM(CASE WHEN ie.stay_id IS NULL
                     OR TRIM(ie.stay_id) = '' THEN 1 ELSE 0 END) AS missing_stay_id,
       SUM(CASE WHEN ie.itemid IS NULL
                     OR TRIM(ie.itemid) = '' THEN 1 ELSE 0 END) AS missing_itemid,
       SUM(CASE WHEN ie.amount IS NULL
                     OR TRIM(ie.amount) = '' THEN 1 ELSE 0 END) AS missing_amount,
       SUM(CASE WHEN ie.totalamount IS NULL
                     OR TRIM(ie.totalamount) = '' THEN 1 ELSE 0 END) AS missing_total_bag_volume,
       SUM(CASE WHEN ie.amountuom IS NULL
                     OR TRIM(ie.amountuom) = '' THEN 1 ELSE 0 END) AS missing_uom,
       SUM(CASE WHEN ie.patientweight IS NULL
                     OR TRIM(ie.patientweight) = '' THEN 1 ELSE 0 END) AS missing_weight,
       SUM(CASE WHEN ie.statusdescription IS NULL
                     OR TRIM(ie.statusdescription) = '' THEN 1 ELSE 0 END) AS missing_status
FROM   raw_inputevents AS ie
       INNER JOIN
       raw_d_items AS di
       ON ie.itemid = di.itemid
WHERE  di.category LIKE '%Nutrition%';

-- 5. Quick Min/Max Range Check (Spotting obvious outliers or negative numbers)
-- Helps catch typos like 0 kg weights or negative infusion volumes before cleaning.
SELECT MIN(TRY_CAST (ie.amount AS FLOAT)) AS min_amount,
       MAX(TRY_CAST (ie.amount AS FLOAT)) AS max_amount,
       MIN(TRY_CAST (ie.patientweight AS FLOAT)) AS min_weight_kg,
       MAX(TRY_CAST (ie.patientweight AS FLOAT)) AS max_weight_kg
FROM   raw_inputevents AS ie
       INNER JOIN
       raw_d_items AS di
       ON ie.itemid = di.itemid
WHERE  di.category LIKE '%Nutrition%';

-- 6. Referential Integrity (Orphan Records Check across Nutrition & Diagnoses)
-- Confirming nutrition logs and ICD diagnosis codes match our master tables.
SELECT COUNT(*) AS orphan_nutrition_stays
FROM   raw_inputevents AS ie
       INNER JOIN
       raw_d_items AS di
       ON ie.itemid = di.itemid
       LEFT OUTER JOIN
       raw_icustays AS icu
       ON ie.stay_id = icu.stay_id
WHERE  di.category LIKE '%Nutrition%'
       AND icu.stay_id IS NULL;

SELECT COUNT(*) AS orphan_icd_codes
FROM   raw_diagnoses_icd AS dx
       LEFT OUTER JOIN
       raw_d_icd_diagnoses AS d_icd
       ON dx.icd_code = d_icd.icd_code
          AND dx.icd_version = d_icd.icd_version
WHERE  d_icd.icd_code IS NULL;

-- 7. Chronological & ICU Window Consistency
-- Checking for reversed timestamps (end before start) or feeds logged slightly 
-- before/after the official ICU admission window (e.g., during ward transfer).
SELECT SUM(CASE WHEN TRY_CAST (ie.starttime AS DATETIME2) >= TRY_CAST (ie.endtime AS DATETIME2) THEN 1 ELSE 0 END) AS reversed_timestamps,
       SUM(CASE WHEN TRY_CAST (ie.starttime AS DATETIME2) < TRY_CAST (icu.intime AS DATETIME2)
                     OR TRY_CAST (ie.starttime AS DATETIME2) > TRY_CAST (icu.outtime AS DATETIME2) THEN 1 ELSE 0 END) AS logged_outside_icu_window
FROM   raw_inputevents AS ie
       INNER JOIN
       raw_icustays AS icu
       ON ie.stay_id = icu.stay_id
       INNER JOIN
       raw_d_items AS di
       ON ie.itemid = di.itemid
WHERE  di.category LIKE '%Nutrition%';