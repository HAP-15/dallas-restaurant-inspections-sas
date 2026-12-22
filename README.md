# Dallas Restaurant Inspections: Statistical and Predictive Analysis (SAS)

Team final project for ASDS 5301 (Statistical Theory and Applications) at UT Arlington, Fall 2026.
Team: Daniel Ramirez, Humberto Alanis, Landon Nguyen.

## Overview

We used public restaurant inspection records from the City of Dallas to look at what drives inspection scores. The project has three parts:

1. **Statistical inference (Daniel):** Do scores improve between a Routine inspection and its Follow-Up? Does season affect temperature violations?
2. **Regression (Humberto):** What explains a restaurant's Routine inspection score?
3. **Classification (Landon):** Can a model flag inspections that are likely to fail (score below 70)?

Everything was done in SAS.

## Data

City of Dallas Open Data Portal, Restaurant and Food Establishment Inspections (October 2016 to February 2024). The data is not included in this repo because of its size. Download the CSV from the portal and update the file paths at the top of each section of the code.

- Inference and regression used 2023 inspections (9,110 records).
- Classification used the full 2016 to 2024 data (78,013 Routine inspections, 478 failures, 0.61%).

## My part: Regression

Question: how well do establishment type and a restaurant's previous score explain its Routine inspection score?

- Kept 2023 Routine inspections for restaurants inspected at least twice, so every row had a previous score (2,431 inspections from 2,345 restaurants).
- Built a previous score feature with LAG, reset for each restaurant.
- Made an establishment type feature (School, Chain, Grocery, Other) from keywords in the restaurant name, and spot checked a random sample from each group.
- Fit two models in PROC GLM: establishment type alone, then with previous score added.
- Checked assumptions: residual normality, VIF, linearity by previous score group, and Cook's distance. Refit every model on the square root of points deducted to fix skewed residuals.

Results:

- Establishment type alone explained about 12% of the variation (R² = 0.12). Adding previous score raised it to 0.30 (partial F = 630.04, p < .0001).
- Each extra point on the previous inspection added about 0.44 points to the predicted score.
- Holding previous score the same, schools scored 3.49 points higher than Other, chains 2.54 higher and grocery stores 1.25 higher.
- The square root model lowered the residual skew from -0.67 to -0.38 and gave the same conclusions.

## Team results

- Follow-Up scores were 9.55 points higher than Routine scores on average within 90 days (paired t-test, p < .0001). Restaurants that scored 70 to 79 gained 9.53 points within 30 days.
- Temperature violations were linked to season (chi-square = 51.81, p < .0001), peaking in Summer at 20.66%.
- The time-series logistic model reached a lift of 4.7 when flagging the top 5% riskiest inspections, and caught about 49% of failures in the top 20%.

## Files

- `Consolidated_Final_Project_Code.sas`: the team's combined code. Each section was written by a different group member: statistical inference (Daniel Ramirez), regression (Humberto Alanis) and classification (Landon Nguyen). Section headers in the file mark where each part starts and ends.
- `ASDS_5301_Final_Project_Report.pdf`: written report
- `ASDS_5301_Final_Project.pptx`: presentation slides

## Tools

SAS (PROC SQL, PROC GLM, PROC REG, PROC UNIVARIATE, PROC FREQ, PROC LOGISTIC, PROC SGPLOT)

I used Claude (Anthropic) as a helper on parts of this project, including debugging and reviewing my code, giving feedback on the slides and report structure, and setting up this repo and README.
