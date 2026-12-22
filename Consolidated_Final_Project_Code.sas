/*=============================================================================
BEGINNING OF STATISTICAL SIGNIFICANCE TEST (Daniel R.)
=============================================================================*/
/*=============================================================================
DALLAS RESTAURANT INSPECTION FINAL PROJECT

Research Questions:
  • Do Routine and subsequent Follow-Up inspection scores differ?
  • Do restaurants with an initial Routine score of 70-79 improve
       within 30 days?
  • Is season associated with temperature-related violations?

Statistical Methods:
  1: Wilcoxon Signed-Rank Test
  2: Wilcoxon Signed-Rank Test
  3: Pearson Chi-Square Test of Independence

Matching Rules:
  - One pair per restaurant.
  - RQ1: All Routine scores; Follow-Up must occur 1-90 days after Routine.
  - RQ2: Initial Routine scores 70-79; Follow-Up must occur 1-30 days after Routine.
  - A subsequent Routine replaces the pending Routine baseline.
  - Same-day Routine/Follow-Up inspections are not paired.
  - Same-day, same-type duplicate records are deduplicated prior to analysis.
=============================================================================*/

/*=============================================================================
STEP 0: IMPORT DATA
=============================================================================*/
%web_drop_table(WORK.RAW_INSPECTIONS);

FILENAME REFFILE
    '/home/u64438487/sasuser.v94/ASDS 5301/Final Project/Restaurant_and_Food_Scores_Dallas.csv';

PROC IMPORT DATAFILE=REFFILE
    DBMS=CSV
    OUT=WORK.RAW_INSPECTIONS
    REPLACE;
    GETNAMES=YES;
    GUESSINGROWS=MAX;
RUN;


PROC SQL;
    TITLE "Raw Dataset Shape (Rows and Columns)";
    SELECT
        nobs AS Raw_Rows,
        nvar AS Raw_Columns
    FROM DICTIONARY.TABLES
    WHERE libname = 'WORK'
      AND memname = 'RAW_INSPECTIONS';
QUIT;
TITLE;

/*=============================================================================
STEP 1: DATA CLEANING
=============================================================================*/
DATA WORK.INSPECTIONS_CLEAN;
    SET WORK.RAW_INSPECTIONS;

    /* Convert inspection score to numeric if imported as character */
    IF VTYPE('Inspection Score'n) = 'C' THEN
        Score_Num = INPUT(STRIP('Inspection Score'n), ?? BEST32.);
    ELSE
        Score_Num = 'Inspection Score'n;

    /* Convert inspection date if imported as character */
    IF VTYPE('Inspection Date'n) = 'C' THEN
        Sort_Date = INPUT(STRIP('Inspection Date'n), ?? ANYDTDTE10.);
    ELSE
        Sort_Date = 'Inspection Date'n;

    /* Retain valid scores and dates */
    IF MISSING(Score_Num) THEN DELETE;
    IF Score_Num < 0 OR Score_Num > 100 THEN DELETE;
    IF MISSING(Sort_Date) THEN DELETE;

    /* Standardize restaurant identifier and inspection type */
    LENGTH Match_ID $300 Insp_Type_Clean $30;
    Match_ID = CATX(' | ',
        UPCASE(STRIP('Restaurant Name'n)),
        UPCASE(STRIP('Street Address'n))
    );
    Insp_Type_Clean = UPCASE(STRIP('Inspection Type'n));

    /* Exclude records without a usable restaurant identifier */
    IF MISSING(Match_ID) THEN DELETE;

    FORMAT Sort_Date MMDDYY10.;
RUN;

/*=============================================================================
STEP 2: GENERAL DATA QUALITY CHECKS & DEDUPLICATION
=============================================================================*/
/* Overall dataset size and descriptive information */
PROC SQL;
    TITLE "Data Cleaning Summary";
    SELECT
        COUNT(*) AS Total_Valid_Inspection_Records,
        COUNT(DISTINCT Match_ID) AS Unique_Restaurants,
        MIN(Sort_Date) FORMAT=MMDDYY10. AS Earliest_Inspection,
        MAX(Sort_Date) FORMAT=MMDDYY10. AS Latest_Inspection
    FROM WORK.INSPECTIONS_CLEAN;

    TITLE "Inspection Types";
    SELECT
        Insp_Type_Clean,
        COUNT(*) AS Inspection_Count
    FROM WORK.INSPECTIONS_CLEAN
    GROUP BY Insp_Type_Clean
    ORDER BY Inspection_Count DESC;
QUIT;

/* Check for missing restaurant identifiers */
PROC SQL;
    TITLE "Missing Restaurant Identifier Check";
    SELECT COUNT(*) AS Missing_Match_ID_Count
    FROM WORK.INSPECTIONS_CLEAN
    WHERE MISSING(Match_ID);
QUIT;

/* Check for multiple records of the same type on the same date */
PROC SQL;
    CREATE TABLE WORK.SAME_DAY_DUPLICATES AS
    SELECT
        Match_ID,
        Sort_Date FORMAT=MMDDYY10.,
        Insp_Type_Clean,
        COUNT(*) AS Record_Count
    FROM WORK.INSPECTIONS_CLEAN
    WHERE Insp_Type_Clean IN ('ROUTINE', 'FOLLOW-UP')
    GROUP BY Match_ID, Sort_Date, Insp_Type_Clean
    HAVING COUNT(*) > 1;
QUIT;

PROC PRINT DATA=WORK.SAME_DAY_DUPLICATES;
    TITLE "Check: Multiple Same-Type Inspections on the Same Date";
RUN;
TITLE;

/* Deduplicate same-day, same-type inspections (keeps first record per restaurant/date/type) */
PROC SORT DATA=WORK.INSPECTIONS_CLEAN
    OUT=WORK.INSPECTIONS_DEDUP
    NODUPKEY;
    BY Match_ID Sort_Date Insp_Type_Clean;
RUN;

/*=============================================================================
STEP 3: PREPARE INSPECTIONS FOR MATCHING
=============================================================================*/
PROC SORT DATA=WORK.INSPECTIONS_DEDUP
    OUT=WORK.SORTED_INSPECTIONS;
    WHERE Insp_Type_Clean IN ('ROUTINE', 'FOLLOW-UP');
    BY Match_ID Sort_Date;
RUN;

/*=============================================================================
STEP 4: CREATE MATCHED PAIRS FOR RQ1 AND RQ2

Shared matching logic:
  1. Start with a Routine inspection.
  2. A later Routine replaces the pending baseline.
  3. A Follow-Up must occur within the specified window (1-&WINDOW days).
  4. Same-day Follow-Ups are not paired.
  5. A Follow-Up beyond &WINDOW days expires the pending baseline.
  6. Keep only the first qualifying pair per restaurant.

RQ1: All Routine starting scores (1-90 day window).
RQ2: Routine starting scores 70-79 (1-30 day window).
=============================================================================*/
%MACRO CREATE_MATCHED_PAIRS(OUT=, RULE=, WINDOW=);
    DATA WORK.&OUT;
        SET WORK.SORTED_INSPECTIONS;
        BY Match_ID;
        RETAIN Initial_Score Initial_Date Pair_Found;

        /* Reset retained values for each restaurant */
        IF FIRST.Match_ID THEN DO;
            Initial_Score = .;
            Initial_Date  = .;
            Pair_Found    = 0;
        END;

        /* Only search until one qualifying pair is found */
        IF Pair_Found = 0 THEN DO;
            /* A new Routine becomes the pending baseline */
            IF Insp_Type_Clean = 'ROUTINE' THEN DO;
                IF (&RULE) THEN DO;
                    Initial_Score = Score_Num;
                    Initial_Date  = Sort_Date;
                END;
                ELSE DO;
                    /* Clear a baseline that does not meet eligibility */
                    Initial_Score = .;
                    Initial_Date  = .;
                END;
            END;
            /* Look for the subsequent Follow-Up */
            ELSE IF Insp_Type_Clean = 'FOLLOW-UP'
                AND NOT MISSING(Initial_Date) THEN DO;
                Days_Between = Sort_Date - Initial_Date;

                /* Same-day inspections are not assumed to be sequential */
                IF Days_Between = 0 THEN DO;
                    /* Keep pending Routine; do not create a pair */
                END;
                /* Valid Follow-Up within the specified window */
                ELSE IF 1 <= Days_Between <= &WINDOW THEN DO;
                    Followup_Score = Score_Num;
                    Followup_Date  = Sort_Date;
                    Score_Diff     = Followup_Score - Initial_Score;
                    Pair_Found     = 1;
                    OUTPUT;
                END;
                /* Expire baseline if Follow-Up occurs after the window */
                ELSE IF Days_Between > &WINDOW THEN DO;
                    Initial_Score = .;
                    Initial_Date  = .;
                END;
            END;
        END;

        FORMAT Initial_Date Followup_Date MMDDYY10.;
        KEEP Match_ID
             Initial_Date
             Initial_Score
             Followup_Date
             Followup_Score
             Days_Between
             Score_Diff;
    RUN;
%MEND CREATE_MATCHED_PAIRS;

/* RQ1: All qualifying Routine inspections; Follow-Up within 90 days */
%CREATE_MATCHED_PAIRS(
    OUT=RQ1_PAIRS,
    RULE=1,
    WINDOW=90
);

/* RQ2: Initial Routine scores between 70 and 79; Follow-Up within 30 days */
%CREATE_MATCHED_PAIRS(
    OUT=RQ2_PAIRS,
    RULE=%STR(Score_Num >= 70 AND Score_Num <= 79),
    WINDOW=30
);

/* Validation Checks for Matched Pairs */
PROC SQL;
    TITLE "Validation: Matched Pair Counts";
    SELECT COUNT(*) AS RQ1_Pairs FROM WORK.RQ1_PAIRS;
    SELECT COUNT(*) AS RQ2_Pairs FROM WORK.RQ2_PAIRS;

    TITLE "Validation: RQ2 Initial Score Range (Expected 70-79)";
    SELECT
        MIN(Initial_Score) AS Minimum_Initial_Score,
        MAX(Initial_Score) AS Maximum_Initial_Score,
        COUNT(*) AS Number_of_Pairs
    FROM WORK.RQ2_PAIRS;

    TITLE "Validation: RQ2 Days Between Inspections (Expected 1-30)";
    SELECT
        MIN(Days_Between) AS Minimum_Days,
        MAX(Days_Between) AS Maximum_Days,
        MEAN(Days_Between) AS Average_Days,
        SUM(CASE WHEN Days_Between > 30 THEN 1 ELSE 0 END) AS Invalid_Pairs
    FROM WORK.RQ2_PAIRS;

    TITLE "Validation: Duplicate Restaurant Check (RQ1 & RQ2)";
    SELECT Match_ID, COUNT(*) AS Pair_Count
    FROM WORK.RQ1_PAIRS
    GROUP BY Match_ID
    HAVING COUNT(*) > 1;

    SELECT Match_ID, COUNT(*) AS Pair_Count
    FROM WORK.RQ2_PAIRS
    GROUP BY Match_ID
    HAVING COUNT(*) > 1;

    TITLE "Validation: Missing Paired Scores Check (RQ1 & RQ2)";
    SELECT
        COUNT(*) AS Total_Pairs,
        SUM(MISSING(Initial_Score)) AS Missing_Initial,
        SUM(MISSING(Followup_Score)) AS Missing_Followup,
        SUM(MISSING(Score_Diff)) AS Missing_Difference
    FROM WORK.RQ1_PAIRS;

    SELECT
        COUNT(*) AS Total_Pairs,
        SUM(MISSING(Initial_Score)) AS Missing_Initial,
        SUM(MISSING(Followup_Score)) AS Missing_Followup,
        SUM(MISSING(Score_Diff)) AS Missing_Difference
    FROM WORK.RQ2_PAIRS;
QUIT;
TITLE;

/*=============================================================================
STEP 5: DESCRIPTIVE STATISTICS FOR MATCHED PAIRS
=============================================================================*/
PROC SQL;
    TITLE "RQ1: Matched Pair Sample Size";
    SELECT COUNT(*) AS Number_of_Matched_Restaurants
    FROM WORK.RQ1_PAIRS;

    TITLE "RQ1: Routine and Follow-Up Score Summaries";
    SELECT
        MEAN(Initial_Score) AS Mean_Routine,
        MEDIAN(Initial_Score) AS Median_Routine,
        MEAN(Followup_Score) AS Mean_Followup,
        MEDIAN(Followup_Score) AS Median_Followup,
        MEAN(Score_Diff) AS Mean_Difference,
        MEDIAN(Score_Diff) AS Median_Difference
    FROM WORK.RQ1_PAIRS;

    TITLE "RQ2: Matched Pair Sample Size (Initial Score 70-79, 30-Day Window)";
    SELECT COUNT(*) AS Number_of_Matched_Restaurants
    FROM WORK.RQ2_PAIRS;

    TITLE "RQ2: Routine and Follow-Up Score Summaries";
    SELECT
        MEAN(Initial_Score) AS Mean_Routine,
        MEDIAN(Initial_Score) AS Median_Routine,
        MEAN(Followup_Score) AS Mean_Followup,
        MEDIAN(Followup_Score) AS Median_Followup,
        MEAN(Score_Diff) AS Mean_Difference,
        MEDIAN(Score_Diff) AS Median_Difference
    FROM WORK.RQ2_PAIRS;
QUIT;
TITLE;

/*=============================================================================
STEP 6: RQ1 DIAGNOSTICS AND WILCOXON SIGNED-RANK TEST
  H0: The distribution of paired differences is centered at zero.
  HA: The distribution of paired differences is not centered at zero.
=============================================================================*/
PROC UNIVARIATE DATA=WORK.RQ1_PAIRS NORMAL;
    VAR Score_Diff;
    HISTOGRAM Score_Diff / NORMAL;
    QQPLOT Score_Diff / NORMAL(MU=EST SIGMA=EST);
    TITLE "RQ1: Diagnostics and Wilcoxon Signed-Rank Test of Paired Differences";
RUN;

PROC SGPLOT DATA=WORK.RQ1_PAIRS;
    VBOX Score_Diff;
    REFLINE 0 / AXIS=Y LINEATTRS=(PATTERN=DASH);
    TITLE "RQ1: Distribution of Follow-Up Minus Routine Scores";
RUN;
TITLE;

/*=============================================================================
STEP 7: RQ2 DIAGNOSTICS AND WILCOXON SIGNED-RANK TEST
  Eligibility: Initial Routine score 70-79; Follow-Up within 1-30 days.
  H0: The distribution of paired differences is centered at zero.
  HA: The distribution of paired differences is not centered at zero.
=============================================================================*/
PROC UNIVARIATE DATA=WORK.RQ2_PAIRS NORMAL;
    VAR Score_Diff;
    HISTOGRAM Score_Diff / NORMAL;
    QQPLOT Score_Diff / NORMAL(MU=EST SIGMA=EST);
    TITLE "RQ2: Diagnostics and Wilcoxon Signed-Rank Test (Initial Score 70-79, 30-Day Window)";
RUN;

PROC SGPLOT DATA=WORK.RQ2_PAIRS;
    VBOX Score_Diff;
    REFLINE 0 / AXIS=Y LINEATTRS=(PATTERN=DASH);
    TITLE "RQ2: Distribution of Follow-Up Minus Routine Scores";
RUN;
TITLE;

/*=============================================================================
STEP 8: RQ3 RANDOMLY SELECT ONE ROUTINE INSPECTION PER RESTAURANT
  Uses deduplicated dataset; Seed = 5301 for reproducible random selection.
=============================================================================*/
DATA WORK.RQ3_PREP;
    SET WORK.INSPECTIONS_DEDUP;
    WHERE Insp_Type_Clean = 'ROUTINE';
    IF _N_ = 1 THEN CALL STREAMINIT(5301);
    Rand_Key = RAND('UNIFORM');
RUN;

PROC SORT DATA=WORK.RQ3_PREP OUT=WORK.RQ3_SORTED;
    BY Match_ID Rand_Key;
RUN;

DATA WORK.RQ3_DATA;
    SET WORK.RQ3_SORTED;
    BY Match_ID;

    /* Keep one randomly selected Routine inspection per restaurant */
    IF FIRST.Match_ID;

    LENGTH Season $10;
    Insp_Month = MONTH(Sort_Date);

    IF Insp_Month IN (12, 1, 2) THEN Season = 'Winter';
    ELSE IF Insp_Month IN (3, 4, 5) THEN Season = 'Spring';
    ELSE IF Insp_Month IN (6, 7, 8) THEN Season = 'Summer';
    ELSE IF Insp_Month IN (9, 10, 11) THEN Season = 'Fall';

    DROP Insp_Month Rand_Key;
RUN;

/*=============================================================================
STEP 9: IDENTIFY TEMPERATURE-RELATED TEXT VARIABLES
=============================================================================*/
PROC SQL NOPRINT;
    SELECT NLITERAL(NAME)
    INTO :VIOL_VARS SEPARATED BY ' '
    FROM DICTIONARY.COLUMNS
    WHERE LIBNAME = 'WORK'
      AND MEMNAME = 'RQ3_DATA'
      AND TYPE = 'char'
      AND (
          UPCASE(NAME) LIKE 'VIOLATION DESCRIPTION%'
          OR UPCASE(NAME) LIKE 'VIOLATION MEMO%'
      );
QUIT;

/* Stop if the expected violation text fields were not found */
%MACRO CHECK_VIOLATION_FIELDS;
    %IF %SUPERQ(VIOL_VARS) = %THEN %DO;
        %PUT ERROR: No violation description or memo character fields found.;
        %PUT ERROR: Check the imported dataset column names.;
        %ABORT CANCEL;
    %END;
%MEND CHECK_VIOLATION_FIELDS;
%CHECK_VIOLATION_FIELDS;

/*=============================================================================
STEP 10: CREATE TEMPERATURE VIOLATION INDICATOR
  1 = Temperature-related term found in violation text
  0 = No temperature-related term found
=============================================================================*/
DATA WORK.RQ3_DATA;
    SET WORK.RQ3_DATA;
    ARRAY VIOL_TEXT {*} &VIOL_VARS;

    Temp_Violation = 0;

    DO I = 1 TO DIM(VIOL_TEXT);
        IF NOT MISSING(VIOL_TEXT[I]) THEN DO;
            IF PRXMATCH(
                '/\b(TEMP(ERATURE)?|HOT[ -]?HOLDING|COLD[ -]?HOLDING)\b/i',
                STRIP(VIOL_TEXT[I])
            ) > 0 THEN DO;
                Temp_Violation = 1;
                LEAVE;
            END;
        END;
    END;

    DROP I;
RUN;

/*=============================================================================
STEP 11: RQ3 DESCRIPTIVE STATISTICS
=============================================================================*/
PROC FREQ DATA=WORK.RQ3_DATA;
    TABLES Season;
    TITLE "RQ3: Number of Selected Routine Inspections by Season";
RUN;

PROC FREQ DATA=WORK.RQ3_DATA;
    TABLES Temp_Violation;
    TITLE "RQ3: Temperature Violation Frequencies";
RUN;
TITLE;

/*=============================================================================
STEP 12: RQ3 CHI-SQUARE TEST OF INDEPENDENCE
  H0: Season and temperature-violation status are independent.
  HA: Season and temperature-violation status are associated.
=============================================================================*/
PROC FREQ DATA=WORK.RQ3_DATA;
    TABLES Season * Temp_Violation
        / CHISQ EXPECTED CELLCHI2
          PLOTS=MOSAICPLOT;
    TITLE "RQ3: Pearson Chi-Square Test of Season by Temperature Violation";
RUN;
TITLE;

/*=============================================================================
STEP 13: FINAL SAMPLE SIZE SUMMARY
=============================================================================*/
PROC SQL;
    TITLE "Final Project: Analysis Sample Sizes";
    SELECT
        'RQ1: All matched Routine-Follow-Up pairs (90-day window)' AS Research_Question,
        COUNT(*) AS Sample_Size
    FROM WORK.RQ1_PAIRS
    UNION ALL
    SELECT
        'RQ2: Matched pairs with initial score 70-79 (30-day window)',
        COUNT(*)
    FROM WORK.RQ2_PAIRS
    UNION ALL
    SELECT
        'RQ3: One Routine inspection per restaurant',
        COUNT(*)
    FROM WORK.RQ3_DATA;
QUIT;
TITLE;
/*=============================================================================
END OF STATISTICAL SIGNIFICANCE TEST
=============================================================================*/

/*=============================================================================
BEGINNING OF REGRESSION ANALYSIS (Humberto A.)
=============================================================================*/
/* ASDS 5301 Final Project - Regression part                          */
/* Q: how well do establishment type and previous score explain a      */
/*    restaurant's inspection score?                                   */
/* Data: Dallas restaurant inspections, 2023                           */


/* ---------- 1. import + check the data ---------- */
/* validvarname=v7 turns "Restaurant Name" into Restaurant_Name         */
/* guessingrows=max reads every row so long text doesn't get cut off    */
options validvarname=v7;

filename reffile '/home/u64438492/ASDS 5301/FinalProject/Restaurant_and_Food_Establishment_Inspections_(October_2016_to_January_2024)_20261123.csv';

proc import datafile=reffile
    out=work.Inspection
    dbms=csv
    replace;
    getnames=yes;
    guessingrows=max;
run;

proc contents data=Inspection varnum;
run;

/* every value in this CSV is in quotes (even numbers like "97"),  */
/* so SAS reads all columns as Char. dequote() removes the quotes  */
/* and input() turns score and date into numbers.                  */


/* ---------- 2 & 3. clean + feature engineering ---------- */
data insp;
  set Inspection;

  length insp_type $10;
  score     = input(dequote(Inspection_Score), best12.);
  insp_date = input(dequote(Inspection_Date), mmddyy10.);
  insp_type = dequote(Inspection_Type);
  format insp_date mmddyy10.;

  /* keep 2023, routine only, and drop the negative scores */
  if '01JAN2023'd <= insp_date <= '31DEC2023'd;
  if insp_type = 'Routine';
  if score >= 0;

  /* restaurant id = name + address */
  length rest_id $200 name $100;
  name    = upcase(strip(dequote(Restaurant_Name)));
  rest_id = catx('|', name, upcase(strip(dequote(Street_Address))));

  /* establishment type from keywords in the name */
  /* (bar was dropped - the keywords mixed up bars and restaurants) */
  length est_type $10;
  if prxmatch("/\bISD\b|SCHOOL|ELEMENTARY|ACADEMY|MIDDLE|COLLEGE|UNIVERSITY/", name) then est_type = 'School';
  else if prxmatch("/MCDONALD|TACO BELL|WENDY|BURGER KING|SONIC|KFC|CHICK-FIL|POPEYE|SUBWAY|JACK IN THE BOX|WHATABURGER|DOMINO|PIZZA HUT|PAPA JOHN|LITTLE CAESAR|STARBUCKS|DUNKIN|CHIPOTLE|WINGSTOP|DAIRY QUEEN|ARBY|PANDA EXPRESS|CHURCH'S/", name) then est_type = 'Chain';
  else if prxmatch("/KROGER|WALMART|WAL-MART|TOM THUMB|ALDI|FIESTA|SPROUTS|WHOLE FOODS|TARGET|CVS|WALGREENS|7-ELEVEN|7 ELEVEN|MARKET|MERCADO|GROCERY|FOOD MART|DOLLAR/", name) then est_type = 'Grocery';
  else est_type = 'Other';

  /* transformed response: square root of points deducted */
  sqrt_ded = sqrt(100 - score);

  keep rest_id name insp_date score sqrt_ded est_type;
run;

/* drop repeat rows for the same restaurant on the same day */
proc sort data=insp nodupkey;
  by rest_id insp_date;
run;


/* ---------- 4. previous score ---------- */
data reg;
  set insp;
  by rest_id;

  prev_score    = lag(score);
  prev_sqrt_ded = lag(sqrt_ded);

  if first.rest_id then do;
    prev_score    = .;
    prev_sqrt_ded = .;
  end;

  /* keep only rows that have a previous inspection */
  if not missing(prev_score);

  /* dummy variables for the VIF check later */
  is_school  = (est_type = 'School');
  is_chain   = (est_type = 'Chain');
  is_grocery = (est_type = 'Grocery');
run;


/* ---------- 5. EDA ---------- */
proc freq data=reg;
  tables est_type;
run;

/* check the keywords put places in the right group */
proc sort data=reg out=check;
  by est_type;
run;

proc surveyselect data=check out=check_sample method=srs sampsize=10 seed=5301 noprint;
  strata est_type;
run;

proc print data=check_sample;
  var est_type name;
run;

proc means data=reg n mean std min max maxdec=2;
  class est_type;
  var score;
run;

proc sgplot data=reg;
  histogram score;
  title 'Distribution of inspection scores';
run;

proc sgplot data=reg;
  scatter x=prev_score y=score / transparency=0.7;
  reg x=prev_score y=score;
  title 'Current score vs previous score';
run;
title;


/* ---------- 6 & 7. models on the raw score ---------- */

/* Model 1: establishment type */
proc glm data=reg plots=diagnostics;
  class est_type(ref='Other');
  model score = est_type / solution ss3;
  title 'Model 1 (raw score): est_type';
run;
quit;

/* Model 2: add previous score */
/* the Type III test for prev_score = partial F-test for adding it */
proc glm data=reg plots=diagnostics;
  class est_type(ref='Other');
  model score = est_type prev_score / solution ss3;
  output out=res_raw r=resid p=pred;
  title 'Model 2 (raw score): est_type + prev_score';
run;
quit;
title;


/* ---------- 8. check assumptions ---------- */

/* normality of Model 2 residuals */
proc univariate data=res_raw normal;
  var resid;
  histogram resid / normal;
  qqplot resid / normal(mu=est sigma=est);
  title 'Model 2 (raw score) residuals';
run;

/* multicollinearity */
proc reg data=reg;
  model score = is_school is_chain is_grocery prev_score / vif;
  title 'VIF check';
run;
quit;
title;


/* ---------- 9. refit with sqrt(points deducted) ---------- */
/* note: higher sqrt_ded = more points taken off = worse score */

/* Model 1 */
proc glm data=reg plots=diagnostics;
  class est_type(ref='Other');
  model sqrt_ded = est_type / solution ss3;
  title 'Model 1 (sqrt deductions): est_type';
run;
quit;

/* Model 2 */
proc glm data=reg plots=diagnostics;
  class est_type(ref='Other');
  model sqrt_ded = est_type prev_sqrt_ded / solution ss3;
  output out=res_sqrt r=resid p=pred;
  title 'Model 2 (sqrt deductions): est_type + prev_sqrt_ded';
run;
quit;

proc univariate data=res_sqrt normal;
  var resid;
  histogram resid / normal;
  qqplot resid / normal(mu=est sigma=est);
  title 'Model 2 (sqrt deductions) residuals';
run;
title;

/*=============================================================================
END OF REGRESSION ANALYSIS
=============================================================================*/

/*=============================================================================
BEGINNING OF CLASSIFICATION ANALYSIS (Landon N.)
=============================================================================*/
/** Data Imports **/

/*====================================================================
  ASDS-5301 Final Project - Import
====================================================================*/

/* Clean start: remove everything from WORK */
proc datasets lib=work kill nolist;
quit;

options validvarname=v7 compress=yes;

%let path = /home/u63988383/sasuser.v94/ASDS 5301/Final Project;

/** 2023 Data **/
proc import datafile="/home/u63988383/sasuser.v94/ASDS 5301/Final Project/inspections_2023_slim.csv"
    dbms=csv
    out=data_2023
    replace;
    getnames=yes;
    guessingrows=max;
run;

/** Full Data (Oct 2016 - Feb 2024) **/
proc import datafile="/home/u63988383/sasuser.v94/ASDS 5301/Final Project/inspections_full_slim.csv"
    dbms=csv
    out=data_full
    replace;
    getnames=yes;
    guessingrows=max;
run;

/* Check: 9,110 and 78,984 rows, 33 columns each */
proc contents data=data_2023 varnum short; run;
proc contents data=data_full varnum short; run;

/*====================================================================
  Pass/Fail target variable
====================================================================*/
%let cutoff = 70;   /* Dallas official: score >= 70 passes */

%macro make_target(in=, out=);
    data &out;
        set &in;

        /* Routine inspections only (drops Follow-up and Complaint) */
        if Inspection_Type = 'Routine';

        /* Drop invalid scores (a few are negative) */
        if missing(Inspection_Score) or Inspection_Score < 0
           or Inspection_Score > 100 then delete;

        /* ---- TARGET ---- */
        length Result $4;
        if Inspection_Score >= &cutoff then do;
            Fail   = 0;
            Result = 'Pass';
        end;
        else do;
            Fail   = 1;
            Result = 'Fail';
        end;

        label Fail   = "Failed inspection (1 = score < &cutoff)"
              Result = "Inspection result (cutoff = &cutoff)";
    run;

    title "&out: Pass/Fail (cutoff = &cutoff)";
    proc freq data=&out;
        tables Result;
    run;

    title "&out: Failures by year";
    proc freq data=&out;
        tables Inspection_Date * Result / nopercent nocol;
        format Inspection_Date year4.;
    run;
    title;
%mend make_target;

%make_target(in=data_2023, out=insp_2023);
%make_target(in=data_full, out=insp_full);

/*====================================================================
  Exploration
====================================================================*/
%let dsn = insp_full;   /* switch to insp_2023 for 2023 only */

data explore;
    set &dsn;

    /* Violation summaries for THIS inspection (descriptive only - they leak the score) */
    array pts{*} Violation_Points_1-Violation_Points_25;
    num_violations = n(of pts{*});
    total_points   = sum(0, of pts{*});
    num_3pt = 0;
    do i = 1 to dim(pts);
        if pts{i} = 3 then num_3pt + 1;
    end;
    drop i;

    /* Location */
    latitude  = input(scan(Lat_Long_Location, 1, '(), '), best32.);
    longitude = input(scan(Lat_Long_Location, 2, '(), '), best32.);
    has_unit  = not missing(Street_Unit);

    /* Calendar */
    insp_year  = year(Inspection_Date);
    insp_month = month(Inspection_Date);
    insp_dow   = weekday(Inspection_Date);

    format insp_dow downame3.;
    label num_violations = "Number of violations"
          total_points   = "Total violation points"
          num_3pt        = "Number of 3-point violations"
          has_unit       = "Has unit/suite number"
          insp_year      = "Year"
          insp_month     = "Month"
          insp_dow       = "Day of week";
run;

ods graphics on;

/* ---------- NUMERIC: histograms + summary ---------- */
title "&dsn: Numeric feature summary";
proc means data=explore n nmiss mean std min p25 median p75 max maxdec=2;
    var Inspection_Score num_violations total_points num_3pt latitude longitude;
run;

%macro hist(var);
    title "&dsn: Distribution of &var";
    proc sgplot data=explore;
        histogram &var;
        density &var / type=kernel;
    run;
%mend;

%hist(Inspection_Score)
%hist(num_violations)
%hist(total_points)
%hist(num_3pt)
%hist(latitude)
%hist(longitude)

/* Numeric features by Pass/Fail (boxplots - easier to read than histograms here) */
%macro box(var);
    title "&dsn: &var by Result";
    proc sgplot data=explore;
        vbox &var / category=Result;
    run;
%mend;

%box(num_violations)
%box(num_3pt)

/* ---------- CATEGORICAL: counts + fail rate ---------- */
%macro bars(var);
    title "&dsn: Count by &var";
    proc sgplot data=explore;
        vbar &var / datalabel;
    run;

    title "&dsn: Fail rate by &var";
    proc sgplot data=explore;
        vbar &var / response=Fail stat=mean datalabel;
        format Fail percent8.2;
        yaxis label="Fail rate";
    run;
%mend;

%bars(Result)
%bars(insp_year)
%bars(insp_month)
%bars(insp_dow)
%bars(has_unit)

/* Zip code: top 20 by number of inspections */
proc freq data=explore order=freq noprint;
    tables Zip_Code / out=zip_counts;
run;

data zip_top20;
    set zip_counts(obs=20);
run;

title "&dsn: Top 20 zip codes by inspections";
proc sgplot data=zip_top20;
    vbar Zip_Code / response=COUNT datalabel categoryorder=respdesc;
    xaxis type=discrete;
run;

/* Inspection type, from the raw data before the Routine filter */
title "All inspection types (before filtering)";
proc sgplot data=data_full;
    vbar Inspection_Type / datalabel;
run;
title;

/*====================================================================
  Feature prep + log transforms (both datasets)
====================================================================*/
/*====================================================================
  Feature prep + log transforms (both datasets)
====================================================================*/
%macro prep(in=, out=);
    data &out;
        set &in;

        /* Numeric copies of points 1-25 (some import as character when empty) */
        %do k = 1 %to 25;
            vp&k = input(cats(Violation_Points_&k), ?? best12.);
        %end;

        /* Violation counts for THIS inspection (skewed -> log) */
        array pts{*} vp1-vp25;
        num_violations = n(of pts{*});
        total_points   = sum(0, of pts{*});
        num_3pt = 0;
        do i = 1 to dim(pts);
            if pts{i} = 3 then num_3pt + 1;
        end;

        log_nviol  = log(num_violations + 1);
        log_points = log(total_points + 1);
        log_n3pt   = log(num_3pt + 1);

        /* Pre-inspection features (safe to model) */
        latitude  = input(scan(Lat_Long_Location, 1, '(), '), best32.);
        longitude = input(scan(Lat_Long_Location, 2, '(), '), best32.);
        has_unit  = not missing(Street_Unit);
        insp_qtr  = qtr(Inspection_Date);
        weekend   = (weekday(Inspection_Date) in (1, 7));

        /* Drop score, Fail, and raw violation columns - Result is the target */
        drop i vp1-vp25 Inspection_Score Fail Violation_Points_1-Violation_Points_25;
    run;

    title "&out: log-transformed counts";
    proc means data=&out n mean std min median max maxdec=2;
        var num_violations log_nviol total_points log_points num_3pt log_n3pt;
    run;

    proc sgplot data=&out;
        histogram log_nviol;
        density log_nviol / type=kernel;
    run;
    title;
%mend prep;

%prep(in=insp_2023, out=prep_2023);
%prep(in=insp_full, out=prep_full);

/*====================================================================
  Evaluation macro: confusion matrix, precision, recall, F1, PR curve
====================================================================*/
%macro eval_model(data=, prob=p_fail, label=Model, cutoff=);

    /* Default cutoff = observed fail rate (0.5 would predict no fails) */
    %if %length(&cutoff) = 0 %then %do;
        proc sql noprint;
            select mean(Result = 'Fail') into :cutoff trimmed from &data;
        quit;
    %end;

    /* ---- Confusion matrix at the chosen cutoff ---- */
    data _scored;
        set &data;
        length Predicted $4;
        Predicted = ifc(&prob >= &cutoff, 'Fail', 'Pass');
    run;

    title "&label: Confusion matrix (cutoff = &cutoff)";
    proc freq data=_scored;
        tables Result * Predicted / norow nocol nopercent;
    run;

    /* ---- Metrics at the chosen cutoff ---- */
    proc sql;
        create table _m as
        select sum(Result='Fail' and Predicted='Fail') as TP,
               sum(Result='Pass' and Predicted='Fail') as FP,
               sum(Result='Fail' and Predicted='Pass') as FN,
               sum(Result='Pass' and Predicted='Pass') as TN
        from _scored;
    quit;

    data _m;
        set _m;
        length Model $40;
        Model  = "&label";
        Cutoff = &cutoff;
        if TP + FP > 0 then Precision = TP / (TP + FP);
        Recall   = TP / (TP + FN);
        if Precision + Recall > 0 then F1 = 2 * Precision * Recall / (Precision + Recall);
        Accuracy = (TP + TN) / (TP + FP + FN + TN);
    run;

    title "&label: Metrics (positive class = Fail)";
    proc print data=_m noobs;
        var Model Cutoff TP FP FN TN Precision Recall F1 Accuracy;
        format Cutoff 8.4 Precision Recall F1 Accuracy 6.3;
    run;

    /* ---- Cutoff sweep: precision-recall curve + best F1 ---- */
    data _cuts;
        do cutoff = 0.001 to 0.30 by 0.001;
            output;
        end;
    run;

    proc sql;
        create table _sweep as
        select c.cutoff,
               sum(d.Result='Fail' and d.&prob >= c.cutoff) as TP,
               sum(d.Result='Pass' and d.&prob >= c.cutoff) as FP,
               sum(d.Result='Fail' and d.&prob <  c.cutoff) as FN
        from &data d, _cuts c
        group by c.cutoff;
    quit;

    data _sweep;
        set _sweep;
        if TP + FP > 0 then Precision = TP / (TP + FP);
        Recall = TP / (TP + FN);
        if Precision + Recall > 0 then F1 = 2 * Precision * Recall / (Precision + Recall);
    run;

    title "&label: Precision-Recall curve";
    proc sgplot data=_sweep;
        series x=Recall y=Precision;
        xaxis min=0 max=1;
        yaxis min=0;
    run;

    title "&label: Precision, Recall, F1 by cutoff";
    proc sgplot data=_sweep;
        series x=cutoff y=Precision;
        series x=cutoff y=Recall;
        series x=cutoff y=F1 / lineattrs=(thickness=2);
        yaxis label="Score" min=0 max=1;
    run;

    proc sort data=_sweep(where=(F1 > .)) out=_best;
        by descending F1;
    run;

    title "&label: Best F1 cutoff";
    proc print data=_best(obs=1) noobs;
        format cutoff 8.3 Precision Recall F1 6.3;
    run;
    title;
%mend eval_model;

/*====================================================================
  Model 1: Simple logistic regression - 2023
====================================================================*/
title "Model 1 (2023): Result ~ pre-inspection features";
proc logistic data=prep_2023;
    class insp_qtr(ref='1') has_unit(ref='0') weekend(ref='0') / param=ref;
    model Result(event='Fail') = insp_qtr has_unit weekend latitude longitude
          / firth clodds=pl;
    output out=pred_2023 predicted=p_fail;
run;
title;

%eval_model(data=pred_2023, prob=p_fail, label=Model 1 (2023));

/*====================================================================
  Baseline on the same train/test sets as Model 2
====================================================================*/
title "Baseline: pre-inspection features only (train 2016-2021)";
proc logistic data=ts_train;
    class insp_qtr(ref='1') has_unit(ref='0') weekend(ref='0') / param=ref;
    model Result(event='Fail') = insp_qtr has_unit weekend latitude longitude
          / firth;
    score data=ts_test out=test_base;
run;
title;

%eval_model(data=test_base, prob=P_Fail, label=Baseline (test));

/*====================================================================
  Time-series features: each restaurant's inspection history
====================================================================*/

/* 1. Restaurant ID */
data ts1;
    set prep_full;
    length rest_id $300 name_uc addr_uc $150;
    name_uc = upcase(strip(Restaurant_Name));
    addr_uc = upcase(strip(Street_Address));
    rest_id = catx('|', name_uc, addr_uc);
run;

/* 2. Chain indicator: same name at 5+ addresses */
proc sql;
    create table ts2 as
    select a.*, b.n_locations, (b.n_locations >= 5) as chain
    from ts1 a
    left join (select name_uc, count(distinct addr_uc) as n_locations
               from ts1 group by name_uc) b
      on a.name_uc = b.name_uc;
quit;

/* 3. Lagged history - sort by restaurant and date */
proc sort data=ts2;
    by rest_id Inspection_Date;
run;

data ts_data;
    set ts2;
    by rest_id;
    retain prev_nviol prev_points prev_n3pt prev_fail prev_date
           n_prior n_prior_fail sum_prior_points;

    /* Start each restaurant's history fresh */
    if first.rest_id then do;
        call missing(prev_nviol, prev_points, prev_n3pt, prev_fail, prev_date);
        n_prior = 0;  n_prior_fail = 0;  sum_prior_points = 0;
    end;

    /* ---- Features from PAST inspections only ---- */
    first_insp = (n_prior = 0);
    if first_insp then do;          /* imputed with training means after the split */
        call missing(log_prev_nviol, log_prev_points, log_prev_n3pt,
                     log_days_since, log_avg_points);
        prev_fail_flag = 0;
    end;
    else do;
        log_prev_nviol  = log(prev_nviol + 1);
        log_prev_points = log(prev_points + 1);
        log_prev_n3pt   = log(prev_n3pt + 1);
        prev_fail_flag  = prev_fail;
        log_days_since  = log(Inspection_Date - prev_date + 1);
        log_avg_points  = log(sum_prior_points / n_prior + 1);
    end;
    log_n_prior = log(n_prior + 1);
    ever_failed = (n_prior_fail > 0);

    output;

    /* ---- Update history AFTER output: a row never sees itself ---- */
    prev_nviol  = num_violations;
    prev_points = total_points;
    prev_n3pt   = num_3pt;
    prev_fail   = (Result = 'Fail');
    prev_date   = Inspection_Date;
    n_prior          + 1;
    n_prior_fail     + (Result = 'Fail');
    sum_prior_points + total_points;

    drop prev_nviol prev_points prev_n3pt prev_fail prev_date
         sum_prior_points name_uc addr_uc;
run;

title "History features";
proc means data=ts_data n nmiss mean min max maxdec=2;
    var first_insp log_prev_nviol log_prev_points log_prev_n3pt prev_fail_flag
        log_days_since log_avg_points log_n_prior ever_failed chain;
run;

/* Fail rate by history - a quick sanity check */
proc freq data=ts_data;
    tables prev_fail_flag * Result ever_failed * Result first_insp * Result
           / nocol nopercent;
run;
title;

/*====================================================================
  Same time-based split as the baseline
====================================================================*/
data ts_train ts_test;
    set ts_data;
    if year(Inspection_Date) <= 2021 then output ts_train;
    else output ts_test;
run;

/*====================================================================
  Model 2: Time-series logistic regression (no resampling)
====================================================================*/
title "Model 2: history + pre-inspection features (train 2016-2021)";
proc logistic data=ts_train;
    class insp_qtr(ref='1') has_unit(ref='0') weekend(ref='0')
          first_insp(ref='0') prev_fail_flag(ref='0')
          ever_failed(ref='0') chain(ref='0') / param=ref;
    model Result(event='Fail') =
          /* history */
          first_insp log_prev_nviol log_prev_points log_prev_n3pt
          prev_fail_flag ever_failed log_days_since log_avg_points log_n_prior
          /* restaurant / location / calendar */
          chain has_unit latitude longitude insp_qtr weekend
          / firth clodds=pl stb;
    score data=ts_test out=ts_test_scored;
run;
title;

/* Evaluate on the test set (2022-2024) */
%eval_model(data=ts_test_scored, prob=P_Fail, label=Model 2 - TS (test));

/* Side by side with the baseline on the same test period */
%eval_model(data=test_base, prob=P_Fail, label=Baseline (test));

/** Model 2B **/

%macro prec_at_k(data=, prob=P_Fail, label=Model);
    proc sql noprint;
        select count(*), sum(Result = 'Fail') into :n_tot trimmed, :n_fail trimmed
        from &data;
    quit;

    proc sort data=&data out=_sorted;
        by descending &prob;
    run;

    data _pk;
        set _sorted;
        length Model $40;
        retain Model "&label";
        n + 1;
        tp + (Result = 'Fail');
        array ks{6} _temporary_ (0.005 0.01 0.02 0.05 0.10 0.20);
        do j = 1 to 6;
            if n = ceil(&n_tot * ks{j}) then do;
                Top_pct   = ks{j};
                Flagged   = n;
                Precision = tp / n;
                Recall    = tp / &n_fail;
                Lift      = Precision / (&n_fail / &n_tot);
                output;
            end;
        end;
        keep Model Top_pct Flagged tp Precision Recall Lift;
    run;

    title "&label: Precision when flagging the top k% riskiest";
    proc print data=_pk noobs;
        format Top_pct percent6.1 Precision Recall percent8.2 Lift 6.1;
    run;
    title;
%mend prec_at_k;

title "Model 2b: slim time-series model (train 2016-2021)";
proc logistic data=ts_train;
    class first_insp(ref='0') chain(ref='0') weekend(ref='0') / param=ref;
    model Result(event='Fail') = log_avg_points first_insp log_days_since
                                 chain weekend
          / firth clodds=pl;
    score data=ts_test out=ts_test_slim;
run;
title;

%eval_model(data=ts_test_slim, prob=P_Fail, label=Model 2b - slim (test));
%prec_at_k(data=ts_test_slim, prob=P_Fail, label=Model 2b - slim);

%prec_at_k(data=ts_test_scored, prob=P_Fail, label=Model 2 - full);

/*=============================================================================
END OF CLASSIFICATION ANALYSIS
=============================================================================*/
