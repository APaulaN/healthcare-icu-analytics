-- Project Healthcare: ICU Analytics (MIMIC-IV Demo v2.2)
-- Raw tables: (all VARCHAR to prevent load failures)
IF DB_ID('Healthcare_ICU_Analytics') IS NULL
    CREATE DATABASE Healthcare_ICU_Analytics;


GO
USE Healthcare_ICU_Analytics;


GO
DROP TABLE IF EXISTS raw_patients;

CREATE TABLE raw_patients (
    subject_id        VARCHAR (50), --patient id
    gender            VARCHAR (10),
    anchor_age        VARCHAR (10), --age(>89 grouped as 91)
    anchor_year       VARCHAR (10), --fake future year for privacy; time intervals remain exact
    anchor_year_group VARCHAR (50), -- real 3-year admission window (e.g., 2011 - 2013, 2017 - 2019)
    dod               VARCHAR (50) --date of death(NULL if survived)
);

DROP TABLE IF EXISTS raw_icustays;

CREATE TABLE raw_icustays (
    subject_id     VARCHAR (50) ,
    hadm_id        VARCHAR (50) , --hospital admission ID
    stay_id        VARCHAR (50) ,
    first_careunit VARCHAR (100),
    last_careunit  VARCHAR (100),
    intime         VARCHAR (50) , --ICU admission timestamp
    outtime        VARCHAR (50) , --ICU discharge timestamp
    los            VARCHAR (50)  --lngth of stay in days
);

DROP TABLE IF EXISTS raw_d_items;

CREATE TABLE raw_d_items (
    itemid          VARCHAR (50) , --item code linking to inputevents
    label           VARCHAR (255),
    abbreviation    VARCHAR (100),
    linksto         VARCHAR (50) , -- target event table
    category        VARCHAR (100),
    unitname        VARCHAR (50) ,
    param_type      VARCHAR (50) ,
    lownormalvalue  VARCHAR (50) ,
    highnormalvalue VARCHAR (50) 
);

DROP TABLE IF EXISTS raw_inputevents;

CREATE TABLE raw_inputevents (
    subject_id                    VARCHAR (50) ,
    hadm_id                       VARCHAR (50) ,
    stay_id                       VARCHAR (50) ,
    caregiver_id                  VARCHAR (50) , -- professional ID who logged the event
    starttime                     VARCHAR (50) ,
    endtime                       VARCHAR (50) ,
    storetime                     VARCHAR (50) , -- time recorded in EHR
    itemid                        VARCHAR (50) , -- links to d_items
    amount                        VARCHAR (50) , -- actual volume/dose infused
    amountuom                     VARCHAR (50) , -- unit of measure (mL)
    rate                          VARCHAR (50) , -- infusion rate (mL/h
    rateuom                       VARCHAR (50) ,
    orderid                       VARCHAR (50) ,
    linkorderid                   VARCHAR (50) , --links split/paused bags of the same orde
    ordercategoryname             VARCHAR (100),
    secondaryordercategoryname    VARCHAR (100),
    ordercomponenttypedescription VARCHAR (100),
    ordercategorydescription      VARCHAR (50) ,
    patientweight                 VARCHAR (50) ,
    totalamount                   VARCHAR (50) , --total bag volume prescribed
    totalamountuom                VARCHAR (50) ,
    isopenbag                     VARCHAR (10) , --1:if open feeding system/bag
    continueinnextdept            VARCHAR (10) ,
    statusdescription             VARCHAR (50) , --FinishedRunning, Paused, Stopped, Rewritten
    originalamount                VARCHAR (50) , --initial ordered amount before changes
    originalrate                  VARCHAR (50) 
);

DROP TABLE IF EXISTS raw_diagnoses_icd;

CREATE TABLE raw_diagnoses_icd (
    subject_id  VARCHAR (50),
    hadm_id     VARCHAR (50),
    seq_num     VARCHAR (50), -- 1 = primary diagnosis
    icd_code    VARCHAR (50),
    icd_version VARCHAR (10) -- 9 or 10
);

DROP TABLE IF EXISTS raw_d_icd_diagnoses;

CREATE TABLE raw_d_icd_diagnoses (
    icd_code    VARCHAR (50) ,
    icd_version VARCHAR (10) ,
    long_title  VARCHAR (500)
);

GO
-- Load source CSVs (update the local path below to match --your folder; 0x0a handles Linux line breaks)
BULK INSERT raw_patients FROM 'C:\Users\Lenovo\Documents\HDS\SQL Estudos\Power BI Estudos\PORTIFOLIO\Portfolio\healthcare-icu-analytics\raw_data\mimic-iv-clinical-database-demo-2.2\hosp\patients.csv'
    WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDTERMINATOR = ',', ROWTERMINATOR = '0x0a', TABLOCK);

BULK INSERT raw_icustays FROM 'C:\Users\Lenovo\Documents\HDS\SQL Estudos\Power BI Estudos\PORTIFOLIO\Portfolio\healthcare-icu-analytics\raw_data\mimic-iv-clinical-database-demo-2.2\icu\icustays.csv'
    WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDTERMINATOR = ',', ROWTERMINATOR = '0x0a', TABLOCK);

BULK INSERT raw_d_items FROM 'C:\Users\Lenovo\Documents\HDS\SQL Estudos\Power BI Estudos\PORTIFOLIO\Portfolio\healthcare-icu-analytics\raw_data\mimic-iv-clinical-database-demo-2.2\icu\d_items.csv'
    WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDTERMINATOR = ',', ROWTERMINATOR = '0x0a', TABLOCK);

BULK INSERT raw_inputevents FROM 'C:\Users\Lenovo\Documents\HDS\SQL Estudos\Power BI Estudos\PORTIFOLIO\Portfolio\healthcare-icu-analytics\raw_data\mimic-iv-clinical-database-demo-2.2\icu\inputevents.csv'
    WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDTERMINATOR = ',', ROWTERMINATOR = '0x0a', TABLOCK);

BULK INSERT raw_diagnoses_icd FROM 'C:\Users\Lenovo\Documents\HDS\SQL Estudos\Power BI Estudos\PORTIFOLIO\Portfolio\healthcare-icu-analytics\raw_data\mimic-iv-clinical-database-demo-2.2\hosp\diagnoses_icd.csv'
    WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDTERMINATOR = ',', ROWTERMINATOR = '0x0a', TABLOCK);

BULK INSERT raw_d_icd_diagnoses FROM 'C:\Users\Lenovo\Documents\HDS\SQL Estudos\Power BI Estudos\PORTIFOLIO\Portfolio\healthcare-icu-analytics\raw_data\mimic-iv-clinical-database-demo-2.2\hosp\d_icd_diagnoses.csv'
    WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDTERMINATOR = ',', ROWTERMINATOR = '0x0a', TABLOCK);
