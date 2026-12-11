-- Analytical KPI Views for Power BI
-- Create clean, business-ready SQL views covering ICU unit financials,
-- caloric/protein adequacy, ASPEN/ESPEN early feeding (< 48h), clinical risks, and ICU readmissions.
USE Healthcare_ICU_Analytics;

GO
-- 1. Executive & Financial KPIs by ICU Care Unit
CREATE OR ALTER VIEW vw_icu_unit_kpis
AS
WITH stay_totals AS (
    SELECT icu.stay_id,
           icu.subject_id,
           icu.first_careunit,
           icu.los_days,
           SUM(CASE WHEN ni.nutrition_route = 'Enteral' THEN ni.volume_ml ELSE 0 END) AS total_enteral_ml,
           SUM(CASE WHEN ni.nutrition_route = 'Parenteral' THEN ni.volume_ml ELSE 0 END) AS total_parenteral_ml,
           SUM(CASE WHEN ni.uom <> 'ml' THEN ni.amount_infused ELSE 0 END) AS total_supplement_grams,
           SUM(ni.infused_cost_usd) AS total_infused_cost_usd,
           SUM(ni.discarded_cost_usd) AS total_discarded_cost_usd
    FROM clean_icustays AS icu
    INNER JOIN clean_nutrition_infusions AS ni ON icu.stay_id = ni.stay_id
    GROUP BY icu.stay_id, icu.subject_id, icu.first_careunit, icu.los_days
)
SELECT first_careunit AS icu_unit,
       COUNT(stay_id) AS total_nutrition_stays,
       COUNT(DISTINCT subject_id) AS unique_patients,
       ROUND(AVG(los_days), 1) AS avg_icu_los_days,
       ROUND(SUM(total_enteral_ml), 0) AS total_enteral_ml,
       ROUND(SUM(total_parenteral_ml), 0) AS total_parenteral_ml,
       ROUND(SUM(total_supplement_grams), 0) AS total_supplement_grams,
       ROUND(SUM(total_infused_cost_usd), 2) AS total_infused_cost_usd,
       ROUND(SUM(total_discarded_cost_usd), 2) AS total_discarded_cost_usd,
       ROUND(100.0 * SUM(total_discarded_cost_usd) / NULLIF(SUM(total_infused_cost_usd + total_discarded_cost_usd), 0), 1) AS waste_pct_of_spend,
       ROUND(SUM(total_infused_cost_usd) / NULLIF(SUM(los_days), 0), 2) AS avg_nutrition_cost_per_icu_day_usd
FROM stay_totals
GROUP BY first_careunit;


GO
-- 2. Patient-Level Nutritional Adequacy & Fasting Downtime
CREATE OR ALTER VIEW vw_patient_nutrition_adequacy
AS
WITH   stay_summary
AS     (SELECT   icu.stay_id,
                 icu.subject_id,
                 icu.first_careunit AS icu_unit,
                 icu.los_days,
                 icu.is_readmission,
                 icu.died_in_icu,
                 MAX(ni.clean_weight_kg) AS weight_kg,
                 MAX(CAST (ni.is_obesity_flag AS INT)) AS is_obesity_flag,
                 SUM(ni.kcal_delivered) AS total_kcal_delivered,
                 SUM(ni.protein_delivered_g) AS total_protein_delivered_g,
                 SUM(ni.infused_cost_usd) AS total_infused_cost_usd,
                 SUM(ni.discarded_cost_usd) AS total_discarded_cost_usd,
                 ROUND(SUM(COALESCE (ni.downtime_after_hrs, 0)), 1) AS total_fasting_hours,
                 COUNT(CASE WHEN ni.status_desc = 'Stopped' THEN 1 END) AS unplanned_stops_count
        FROM     clean_icustays AS icu
                 INNER JOIN
                 clean_nutrition_infusions AS ni
                 ON icu.stay_id = ni.stay_id
        GROUP BY icu.stay_id, icu.subject_id, icu.first_careunit, icu.los_days, icu.is_readmission, icu.died_in_icu)
SELECT stay_id,
       subject_id,
       icu_unit,
       los_days,
       is_readmission,
       died_in_icu,
       weight_kg,
       is_obesity_flag,
       ROUND(total_kcal_delivered / NULLIF (los_days, 0), 0) AS avg_kcal_per_day,
       ROUND(100.0 * (total_kcal_delivered / NULLIF (los_days, 0)) / NULLIF (weight_kg * 25.0, 0), 1) AS caloric_adequacy_pct,
       ROUND(total_protein_delivered_g / NULLIF (los_days, 0), 1) AS avg_protein_g_per_day,
       ROUND(100.0 * (total_protein_delivered_g / NULLIF (los_days, 0)) / NULLIF (weight_kg * 1.3, 0), 1) AS protein_adequacy_pct,
       CASE WHEN (total_kcal_delivered / NULLIF (los_days, 0)) / NULLIF (weight_kg * 25.0, 0) >= 0.80 THEN 'Adequate (>= 80%)' WHEN (total_kcal_delivered / NULLIF (los_days, 0)) / NULLIF (weight_kg * 25.0, 0) >= 0.50 THEN 'Moderate Deficit (50-79%)' ELSE 'Severe Deficit (< 50%)' END AS adequacy_status,
       total_fasting_hours,
       unplanned_stops_count,
       total_infused_cost_usd,
       total_discarded_cost_usd
FROM   stay_summary
WHERE  los_days >= 1;


GO
-- 3. ASPEN/ESPEN Guideline: Early (< 48h) vs. Late (>= 48h) Enteral Feeding Initiation
CREATE OR ALTER VIEW vw_early_vs_late_feeding
AS
WITH     enteral_start
AS       (SELECT   icu.stay_id,
                   icu.subject_id,
                   icu.first_careunit AS icu_unit,
                   icu.los_days,
                   icu.died_in_icu,
                   DATEDIFF(HOUR, icu.intime, MIN(ni.start_time)) AS hours_to_first_feed,
                   SUM(ni.infused_cost_usd) AS total_enteral_cost_usd
          FROM     clean_icustays AS icu
                   INNER JOIN
                   clean_nutrition_infusions AS ni
                   ON icu.stay_id = ni.stay_id
          WHERE    ni.nutrition_route = 'Enteral'
          GROUP BY icu.stay_id, icu.subject_id, icu.first_careunit, icu.intime, icu.los_days, icu.died_in_icu)
SELECT   CASE WHEN hours_to_first_feed < 48 THEN 'Early EN (< 48h)' ELSE 'Late EN (>= 48h)' END AS feeding_timing,
         COUNT(stay_id) AS total_stays,
         ROUND(AVG(CAST (hours_to_first_feed AS FLOAT)), 1) AS avg_hours_to_start,
         ROUND(AVG(los_days), 1) AS avg_icu_los_days,
         ROUND(AVG(total_enteral_cost_usd), 2) AS avg_enteral_cost_per_stay_usd,
         SUM(CAST (died_in_icu AS INT)) AS icu_deaths,
         ROUND(100.0 * SUM(CAST (died_in_icu AS INT)) / COUNT(stay_id), 1) AS icu_mortality_pct
FROM     enteral_start
WHERE    hours_to_first_feed >= 0
GROUP BY CASE WHEN hours_to_first_feed < 48 THEN 'Early EN (< 48h)' ELSE 'Late EN (>= 48h)' END;


GO
-- 4. Clinical Risk & Nutrition Route Outcomes (Sepsis, Malnutrition & TPN vs. EN)
CREATE OR ALTER VIEW vw_clinical_risk_outcomes
AS
WITH     stay_routes
AS       (SELECT   stay_id,
                   MAX(CASE WHEN nutrition_route = 'Parenteral' THEN 1 ELSE 0 END) AS used_parenteral,
                   SUM(infused_cost_usd) AS total_nutrition_cost_usd,
                   SUM(discarded_cost_usd) AS total_discarded_cost_usd
          FROM     clean_nutrition_infusions
          GROUP BY stay_id)
SELECT   CASE WHEN sr.used_parenteral = 1 THEN 'Any Parenteral (TPN/PPN)' ELSE 'Enteral Only (EN)' END AS nutrition_modality,
         COUNT(icu.stay_id) AS total_stays,
         SUM(CAST (dx.has_sepsis AS INT)) AS sepsis_stays,
         SUM(CAST (dx.has_malnutrition AS INT)) AS malnutrition_stays,
         SUM(CAST (dx.has_catheter_inf AS INT)) AS catheter_infection_stays,
         ROUND(AVG(icu.los_days), 1) AS avg_icu_los_days,
         ROUND(AVG(sr.total_nutrition_cost_usd), 2) AS avg_cost_per_stay_usd,
         ROUND(AVG(sr.total_discarded_cost_usd), 2) AS avg_waste_per_stay_usd,
         SUM(CAST (icu.died_in_icu AS INT)) AS icu_deaths,
         ROUND(100.0 * SUM(CAST (icu.died_in_icu AS INT)) / COUNT(icu.stay_id), 1) AS icu_mortality_pct
FROM     clean_icustays AS icu
         INNER JOIN
         stay_routes AS sr
         ON icu.stay_id = sr.stay_id
         LEFT OUTER JOIN
         clean_diagnoses AS dx
         ON icu.hadm_id = dx.hadm_id
GROUP BY CASE WHEN sr.used_parenteral = 1 THEN 'Any Parenteral (TPN/PPN)' ELSE 'Enteral Only (EN)' END;


GO
-- 5. ICU Readmissions vs. First Stay Nutrition Summary
CREATE OR ALTER VIEW vw_readmission_nutrition_summary
AS
WITH   stay_metrics
AS     (SELECT   icu.stay_id,
                 icu.subject_id,
                 icu.hadm_id,
                 icu.stay_number,
                 CASE WHEN icu.is_readmission = 1 THEN 'Readmission (Stay >= 2)' ELSE 'First ICU Stay (Stay 1)' END AS admission_type,
                 icu.first_careunit AS icu_unit,
                 icu.los_days,
                 icu.died_in_icu,
                 dx.primary_diagnosis,
                 dx.has_malnutrition,
                 dx.has_sepsis,
                 dx.has_catheter_inf,
                 DATEDIFF(HOUR, icu.intime, MIN(ni.start_time)) AS hours_to_first_feed,
                 ROUND(SUM(COALESCE (ni.downtime_after_hrs, 0)), 1) AS total_fasting_hours,
                 COUNT(CASE WHEN ni.status_desc = 'Stopped' THEN 1 END) AS unplanned_stops,
                 ROUND(100.0 * (SUM(ni.kcal_delivered) / NULLIF (icu.los_days, 0)) / NULLIF (MAX(ni.clean_weight_kg) * 25.0, 0), 1) AS caloric_adequacy_pct,
                 SUM(ni.infused_cost_usd) AS total_infused_cost_usd,
                 SUM(ni.discarded_cost_usd) AS total_discarded_cost_usd
        FROM     clean_icustays AS icu
                 INNER JOIN
                 clean_nutrition_infusions AS ni
                 ON icu.stay_id = ni.stay_id
                 LEFT OUTER JOIN
                 clean_diagnoses AS dx
                 ON icu.hadm_id = dx.hadm_id
        GROUP BY icu.stay_id, icu.subject_id, icu.hadm_id, icu.stay_number, icu.is_readmission, icu.first_careunit, icu.intime, icu.los_days, icu.died_in_icu, dx.primary_diagnosis, dx.has_malnutrition, dx.has_sepsis, dx.has_catheter_inf)
SELECT stay_id,
       subject_id,
       stay_number,
       admission_type,
       icu_unit,
       los_days,
       primary_diagnosis,
       has_malnutrition,
       has_sepsis,
       has_catheter_inf,
       hours_to_first_feed,
       CASE WHEN hours_to_first_feed < 48 THEN 'Early (< 48h)' ELSE 'Late (>= 48h)' END AS feeding_timing,
       total_fasting_hours,
       unplanned_stops,
       caloric_adequacy_pct,
       total_infused_cost_usd,
       total_discarded_cost_usd,
       died_in_icu
FROM   stay_metrics;
GO
