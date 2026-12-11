-- Exploratory Data Analysis (EDA)
-- Investigate nutrition orders, formula costs, workflow delays, patient targets, and ICU readmissions

USE Healthcare_ICU_Analytics;
GO

-- 1. Dataset time window and cohort check
-- Checking how many patients and ICU stays received nutrition and what real 3-year period they belong to
SELECT 
    COUNT(DISTINCT p.subject_id) AS patients_with_nutrition,
    COUNT(DISTINCT icu.stay_id) AS stays_with_nutrition,
    MIN(p.anchor_year_group) AS cohort_start,
    MAX(p.anchor_year_group) AS cohort_end,
    MIN(TRY_CAST(ie.starttime AS DATETIME2)) AS earliest_shifted_date,
    MAX(TRY_CAST(ie.endtime AS DATETIME2)) AS latest_shifted_date
FROM raw_patients AS p
INNER JOIN raw_icustays AS icu ON p.subject_id = icu.subject_id
INNER JOIN raw_inputevents AS ie ON icu.stay_id = ie.stay_id
INNER JOIN raw_d_items AS di ON ie.itemid = di.itemid
WHERE di.category LIKE '%Nutrition%';

-- 2. Pump status breakdown
-- Checking event statuses to see if there are 'Rewritten' orders (edited prescriptions that were never infused)
SELECT 
    ie.statusdescription AS pump_status,
    COUNT(*) AS total_events,
    ROUND(SUM(TRY_CAST(ie.amount AS FLOAT)), 1) AS total_logged_amount
FROM raw_inputevents AS ie
INNER JOIN raw_d_items AS di ON ie.itemid = di.itemid
WHERE di.category LIKE '%Nutrition%'
GROUP BY ie.statusdescription
ORDER BY total_events DESC;

-- 3. Comparing diet types: Standard vs. Specialized formulas, Protein modules, and TPN
-- Checking utilization, estimated spend, and bag discard (prescription/bags expire after 24h or when stopped early)
WITH categorized_feeds AS (
    SELECT 
        di.itemid,
        ie.statusdescription,
        LOWER(TRIM(ie.amountuom)) AS uom,
        LOWER(TRIM(ie.totalamountuom)) AS totalamount_uom,
        TRY_CAST(ie.amount AS FLOAT) AS infused_amt,
        COALESCE(TRY_CAST(ie.totalamount AS FLOAT), TRY_CAST(ie.amount AS FLOAT)) AS bag_amt,
        ROUND(DATEDIFF(MINUTE, TRY_CAST(ie.starttime AS DATETIME2), TRY_CAST(ie.endtime AS DATETIME2)) / 60.0, 2) AS duration_hrs,
        CASE 
            WHEN di.itemid IN ('225916', '225917', '225920', '225947', '225948', '225969') 
                THEN '4. Parenteral Nutrition (TPN/PPN)'
            WHEN LOWER(TRIM(ie.amountuom)) <> 'ml' 
                THEN '3. Protein Supplement Module (g)'
            WHEN di.itemid IN ('228351', '229296', '228383', '225930', '225934', '229012') 
                THEN '2. Enteral - Specialized / High-Protein (mL)'
            ELSE '1. Enteral - Standard / High-Calorie (mL)'
        END AS diet_type,
        CASE 
            WHEN di.itemid IN ('225916', '225917', '225920', '225947', '225948', '225969') THEN 0.080
            WHEN di.itemid = '225970' THEN 0.260
            WHEN di.itemid IN ('228351', '229296', '228383', '225930', '225934', '229012') THEN 0.035
            WHEN di.itemid IN ('229295', '229011', '229013', '229010', '229297', '228135') THEN 0.022
            ELSE 0.016
        END AS unit_cost_usd
    FROM raw_inputevents AS ie
    INNER JOIN raw_d_items AS di ON ie.itemid = di.itemid
    WHERE di.category LIKE '%Nutrition%'
      AND ie.statusdescription <> 'Rewritten'
      AND TRY_CAST(ie.amount AS FLOAT) > 0
)
SELECT 
    diet_type,
    COUNT(*) AS total_infusions,
    ROUND(SUM(infused_amt), 0) AS total_infused_units,
    ROUND(SUM(infused_amt * unit_cost_usd), 2) AS est_infused_cost_usd,
    ROUND(SUM(
        CASE 
            WHEN uom = totalamount_uom AND bag_amt > infused_amt AND statusdescription = 'Stopped'
                THEN (bag_amt - infused_amt) * unit_cost_usd
            WHEN uom = totalamount_uom AND bag_amt > infused_amt AND duration_hrs > 24
                THEN (bag_amt - infused_amt) * unit_cost_usd
            ELSE 0 
        END
    ), 2) AS est_discarded_cost_usd
FROM categorized_feeds
GROUP BY diet_type
ORDER BY diet_type;

-- 4. Hospital spend and ICU length of stay by primary clinical condition
-- Checking how primary diagnoses (Malnutrition, Sepsis, Respiratory Failure) relate to nutrition cost and ICU days
WITH stay_conditions AS (
    SELECT 
        icu.stay_id,
        TRY_CAST(icu.los AS FLOAT) AS los_days,
        CASE 
            WHEN dx.icd_code LIKE 'E40%' OR dx.icd_code LIKE 'E41%' OR dx.icd_code LIKE 'E42%' 
              OR dx.icd_code LIKE 'E43%' OR dx.icd_code LIKE 'E44%' OR dx.icd_code LIKE 'E45%' 
              OR dx.icd_code LIKE 'E46%' OR dx.icd_code LIKE '260%' OR dx.icd_code LIKE '261%' 
              OR dx.icd_code LIKE '262%' OR dx.icd_code LIKE '263%' THEN 'Malnutrition'
            WHEN dx.icd_code LIKE '038%' OR dx.icd_code LIKE 'A40%' OR dx.icd_code LIKE 'A41%' 
              OR dx.icd_code LIKE 'R652%' OR dx.icd_code IN ('99591', '99592', '78552') THEN 'Sepsis / Septicemia'
            WHEN dx.icd_code LIKE 'J96%' OR dx.icd_code IN ('51881', '51882', '51884') THEN 'Respiratory Failure'
            ELSE 'Other ICU Conditions'
        END AS clinical_condition,
        CASE 
            WHEN di.itemid IN ('225916', '225917', '225920', '225947', '225948', '225969') THEN TRY_CAST(ie.amount AS FLOAT) * 0.080
            WHEN di.itemid = '225970' THEN TRY_CAST(ie.amount AS FLOAT) * 0.260
            WHEN di.itemid IN ('228351', '229296', '228383', '225930', '225934', '229012') THEN TRY_CAST(ie.amount AS FLOAT) * 0.035
            WHEN di.itemid IN ('229295', '229011', '229013', '229010', '229297', '228135') THEN TRY_CAST(ie.amount AS FLOAT) * 0.022
            ELSE TRY_CAST(ie.amount AS FLOAT) * 0.016
        END AS event_cost_usd
    FROM raw_icustays AS icu
    INNER JOIN raw_inputevents AS ie ON icu.stay_id = ie.stay_id
    INNER JOIN raw_d_items AS di ON ie.itemid = di.itemid
    LEFT JOIN raw_diagnoses_icd AS dx ON icu.hadm_id = dx.hadm_id AND dx.seq_num = '1'
    WHERE di.category LIKE '%Nutrition%'
      AND ie.statusdescription <> 'Rewritten'
      AND TRY_CAST(ie.amount AS FLOAT) > 0
)
SELECT 
    clinical_condition,
    COUNT(DISTINCT stay_id) AS total_stays,
    ROUND(AVG(los_days), 1) AS avg_icu_days,
    ROUND(SUM(event_cost_usd) / COUNT(DISTINCT stay_id), 2) AS avg_nutrition_cost_per_stay_usd
FROM stay_conditions
GROUP BY clinical_condition
ORDER BY avg_nutrition_cost_per_stay_usd DESC;

-- 5. Hospital workflow check: Which shift has the most feeding interruptions?
-- Checking when enteral infusions are stopped (baths, imaging, surgery) and fasting gaps until restart
WITH feed_gaps AS (
    SELECT 
        ie.stay_id,
        ie.statusdescription,
        TRY_CAST(ie.endtime AS DATETIME2) AS end_time,
        LEAD(TRY_CAST(ie.starttime AS DATETIME2)) OVER (
            PARTITION BY ie.stay_id ORDER BY TRY_CAST(ie.starttime AS DATETIME2)
        ) AS next_start_time,
        CASE 
            WHEN DATEPART(HOUR, TRY_CAST(ie.endtime AS DATETIME2)) BETWEEN 6 AND 11 THEN '1. Morning (06:00 - 11:59)'
            WHEN DATEPART(HOUR, TRY_CAST(ie.endtime AS DATETIME2)) BETWEEN 12 AND 17 THEN '2. Afternoon (12:00 - 17:59)'
            WHEN DATEPART(HOUR, TRY_CAST(ie.endtime AS DATETIME2)) BETWEEN 18 AND 23 THEN '3. Evening (18:00 - 23:59)'
            ELSE '4. Night (00:00 - 05:59)'
        END AS hospital_shift
    FROM raw_inputevents AS ie
    INNER JOIN raw_d_items AS di ON ie.itemid = di.itemid
    WHERE di.category LIKE '%Nutrition%'
      AND di.itemid NOT IN ('225916', '225917', '225920', '225947', '225948', '225969')
      AND LOWER(TRIM(ie.amountuom)) = 'ml'
      AND ie.statusdescription <> 'Rewritten'
)
SELECT 
    hospital_shift,
    COUNT(*) AS total_feed_endings,
    SUM(CASE WHEN statusdescription = 'Stopped' THEN 1 ELSE 0 END) AS unplanned_stops,
    ROUND(AVG(
        CASE WHEN next_start_time > end_time 
             THEN DATEDIFF(MINUTE, end_time, next_start_time) / 60.0 
        END
    ), 2) AS avg_fasting_hours
FROM feed_gaps
GROUP BY hospital_shift
ORDER BY hospital_shift;

-- 6. Patient-centered care: Nutritional adequacy & severe deficit (< 50% of target)
-- Checking how many stays reach standard ICU targets (25 kcal/kg/day and 1.3 g protein/kg/day) - Espen/ASPEN guidelines
WITH stay_totals AS (
    SELECT 
        ie.stay_id,
        AVG(CASE WHEN TRY_CAST(ie.patientweight AS FLOAT) BETWEEN 35 AND 250 THEN TRY_CAST(ie.patientweight AS FLOAT) END) AS weight_kg,
        MAX(TRY_CAST(icu.los AS FLOAT)) AS los_days,
        SUM(CASE WHEN LOWER(TRIM(ie.amountuom)) = 'ml' THEN TRY_CAST(ie.amount AS FLOAT) ELSE 0 END) AS infused_ml,
        SUM(CASE WHEN LOWER(TRIM(ie.amountuom)) = 'ml' THEN COALESCE(TRY_CAST(ie.totalamount AS FLOAT), TRY_CAST(ie.amount AS FLOAT)) ELSE 0 END) AS prescribed_ml,
        SUM(CASE WHEN LOWER(TRIM(ie.amountuom)) = 'ml' THEN TRY_CAST(ie.amount AS FLOAT) * 1.2 ELSE TRY_CAST(ie.amount AS FLOAT) * 3.57 END) AS est_kcal,
        SUM(CASE WHEN LOWER(TRIM(ie.amountuom)) = 'ml' THEN TRY_CAST(ie.amount AS FLOAT) * 0.055 ELSE TRY_CAST(ie.amount AS FLOAT) * 0.857 END) AS est_protein_g
    FROM raw_inputevents AS ie
    INNER JOIN raw_d_items AS di ON ie.itemid = di.itemid
    INNER JOIN raw_icustays AS icu ON ie.stay_id = icu.stay_id
    WHERE di.category LIKE '%Nutrition%'
      AND ie.statusdescription <> 'Rewritten'
    GROUP BY ie.stay_id
),
adequacy_groups AS (
    SELECT 
        stay_id,
        100.0 * infused_ml / NULLIF(prescribed_ml, 0) AS prescribed_delivered_pct,
        100.0 * (est_kcal / NULLIF(los_days, 0)) / NULLIF(weight_kg * 25.0, 0) AS caloric_target_pct,
        100.0 * (est_protein_g / NULLIF(los_days, 0)) / NULLIF(weight_kg * 1.3, 0) AS protein_target_pct,
        CASE 
            WHEN (est_kcal / NULLIF(los_days, 0)) / NULLIF(weight_kg * 25.0, 0) >= 0.80 THEN '1. Adequate (>= 80% target)'
            WHEN (est_kcal / NULLIF(los_days, 0)) / NULLIF(weight_kg * 25.0, 0) >= 0.50 THEN '2. Moderate Deficit (50% - 79%)'
            ELSE '3. Severe Deficit (< 50% target)'
        END AS nutritional_status
    FROM stay_totals
    WHERE weight_kg IS NOT NULL 
      AND los_days >= 1
)
SELECT 
    nutritional_status,
    COUNT(*) AS total_stays,
    ROUND(AVG(prescribed_delivered_pct), 1) AS avg_prescribed_delivered_pct,
    ROUND(AVG(caloric_target_pct), 1) AS avg_caloric_target_pct,
    ROUND(AVG(protein_target_pct), 1) AS avg_protein_target_pct
FROM adequacy_groups
GROUP BY nutritional_status
ORDER BY nutritional_status;

-- 7. Early (< 48h) vs. Late (>= 48h) Enteral Feeding (ASPEN/ESPEN guidelines)
-- Checking if starting enteral nutrition within 48h of ICU admission is associated with shorter ICU stays
WITH first_feed AS (
    SELECT 
        icu.stay_id,
        icu.subject_id,
MAX(TRY_CAST(icu.los AS FLOAT)) AS los_days,
MAX(TRY_CAST(icu.outtime AS DATETIME2)) AS outtime,
DATEDIFF(
HOUR,
MAX(TRY_CAST(icu.intime AS DATETIME2)),
MIN(TRY_CAST(ie.starttime AS DATETIME2))
) AS hours_to_start
FROM raw_icustays AS icu
INNER JOIN raw_inputevents AS ie ON icu.stay_id = ie.stay_id
INNER JOIN raw_d_items AS di ON ie.itemid = di.itemid
WHERE di.category LIKE '%Nutrition%'
AND di.itemid NOT IN ('225916', '225917', '225920', '225947', '225948', '225969')
AND ie.statusdescription <> 'Rewritten'
AND TRY_CAST(ie.amount AS FLOAT) > 0
GROUP BY icu.stay_id, icu.subject_id
),
grouped_timing AS (
SELECT
f.stay_id,
f.los_days,
f.hours_to_start,
CASE
WHEN f.hours_to_start < 48 THEN 'Early EN (< 48h)'
ELSE 'Late EN (>= 48h)'
END AS feeding_timing,
CASE
WHEN p.dod IS NOT NULL AND TRY_CAST(p.dod AS DATE) <= CAST(f.outtime AS DATE) THEN 1
ELSE 0
END AS is_icu_death
FROM first_feed AS f
INNER JOIN raw_patients AS p ON f.subject_id = p.subject_id
WHERE f.hours_to_start >= 0
)
SELECT
feeding_timing,
COUNT(stay_id) AS total_stays,
ROUND(AVG(hours_to_start), 1) AS avg_hours_to_start,
ROUND(AVG(los_days), 1) AS avg_icu_days,
SUM(is_icu_death) AS icu_deaths,
ROUND(100.0 * SUM(is_icu_death) / COUNT(stay_id), 1) AS icu_mortality_pct
FROM grouped_timing
GROUP BY feeding_timing
ORDER BY feeding_timing;
GO

-- 8. ICU Readmissions Check (Patients with > 1 ICU Stay)
-- Listing patients who returned to the ICU to see if they received nutrition support and why they were admitted
;WITH repeat_icu_patients AS (
    SELECT subject_id
    FROM raw_icustays
    GROUP BY subject_id
    HAVING COUNT(*) > 1
)
SELECT
icu.subject_id,
icu.stay_id,
ROW_NUMBER() OVER (PARTITION BY icu.subject_id ORDER BY TRY_CAST(icu.intime AS DATETIME2)) AS stay_number,
icu.first_careunit AS icu_unit,
ROUND(TRY_CAST(icu.los AS FLOAT), 1) AS los_days,
CASE WHEN EXISTS (
SELECT 1 FROM raw_inputevents ie
INNER JOIN raw_d_items di ON ie.itemid = di.itemid
WHERE ie.stay_id = icu.stay_id AND di.category LIKE '%Nutrition%' AND ie.statusdescription <> 'Rewritten'
) THEN 'Yes' ELSE 'No' END AS had_nutrition,
d_icd.long_title AS primary_diagnosis
FROM raw_icustays AS icu
INNER JOIN repeat_icu_patients AS rp ON rp.subject_id = icu.subject_id
LEFT JOIN raw_diagnoses_icd AS dx ON icu.hadm_id = dx.hadm_id AND dx.seq_num = '1'
LEFT JOIN raw_d_icd_diagnoses AS d_icd ON dx.icd_code = d_icd.icd_code AND dx.icd_version = d_icd.icd_version
ORDER BY icu.subject_id, stay_number;
GO
