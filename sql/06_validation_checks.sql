-- Validation checks for the analytical views and Power BI figures.
USE Healthcare_ICU_Analytics;
GO

-- Stays and nutrition infusions
SELECT COUNT(DISTINCT stay_id) AS stays_with_nutrition,
       COUNT(*) AS infusion_rows,
       ROUND(SUM(infused_cost_usd), 2) AS infused_cost_usd,
       ROUND(SUM(discarded_cost_usd), 2) AS discarded_cost_usd
FROM clean_nutrition_infusions;

-- Calorie and protein target attainment
SELECT COUNT(*) AS stays,
       ROUND(AVG(caloric_adequacy_pct), 1) AS avg_calorie_adequacy_pct,
       SUM(CASE WHEN caloric_adequacy_pct < 50 THEN 1 ELSE 0 END) AS stays_below_50_pct,
       ROUND(AVG(protein_adequacy_pct), 1) AS avg_protein_adequacy_pct
FROM vw_patient_nutrition_adequacy;

-- Early vs. late enteral feeding
SELECT feeding_timing,
       total_stays,
       avg_icu_los_days
FROM vw_early_vs_late_feeding
ORDER BY feeding_timing;
