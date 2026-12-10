# ENTACT fixed asset update · Ticket #680138

The cutover applies to Vista **EM company 1**. Dispose of the existing assets in October 2026, get Kim’s approval, then import the assets from the revised workbook with a November 2026 depreciation start. Bart coordinates the after-hours window.

| Order | SQL file | Purpose |
| --- | --- | --- |
| 0 | [Workbook staging](00-680138-entact-load-workbook.sql) | Loads the approved workbook rows into `dbo.BIG_EM_Assets_Import` in the target database. |
| 1 | [October disposal](01-680138-entact-dispose-october-2026.sql) | Sets blank disposal months to `10/26` on eligible existing assets and recalculates their schedules. |
| 2 | [November import](02-680138-entact-import-november-2026.sql) | Inserts the revised workbook assets and calculates their schedules. |
| If needed | [Table recovery](03-680138-entact-recover-asset-tables.sql) | Reverses one committed phase using its saved `BackupRunId`. |

## Run settings

1. Open each script in a fresh SSMS query window so it has its own temporary tables. Select the ENTACT **test** database before testing. Run the query below by itself on the same connection to confirm the server and database. Check both values again before the production run.

   ```sql
   SELECT @@SERVERNAME AS ServerName, DB_NAME() AS DatabaseName;
   ```

2. Edit the existing declarations near the top of the file and run the **entire batch**. Use a session with `IMPLICIT_TRANSACTIONS OFF` and no open transaction. The data-changing modes need permission to update the Vista records, execute the native Calculate procedures, and create the recovery tables in `@BackupSchema` where applicable. The default backup schema is `dbo`.
3. Use these actions for the cutover files. For `ROLLBACK` and `COMMIT`, copy `CurrentServer` and `CurrentDatabase` from the reviewed preview into `@ExpectedServer` and `@ExpectedDatabase`. Copy `WorkCount` and `WorkKeyHash` from the same phase’s work summary into `@ExpectedWorkCount` and `@ExpectedWorkKeyHash`. Paste the complete hash as an unquoted `0x...` literal. The hash covers the work keys and the staged values used by that phase. Review a fresh preview after any staging changes. The import workbook count and `WorkCount` can differ when matching assets already exist.

   | `@Action` | What happens |
   | --- | --- |
   | `PREVIEW` | Default. Shows the candidate rows and checks. It exits before applying the phase. |
   | `ROLLBACK` | Runs the phase, including native Calculate and the table backup steps, verifies the results, then rolls back the trial data and recovery tables. Save the results grid for review. |
   | `COMMIT` | Applies the phase and saves the table backups and recovery metadata in the same transaction. Copy the final `BackupRunId`, `BackupSchema`, and `BackupTablePrefix` into the cutover record. |

4. Wait for the final `Result` row. Earlier result grids can appear before later checks complete. If the batch errors, save the SQL error and any `LastEquipment` and `LastAsset` values. Resolve the issue and take a fresh preview before retrying.

## 0. Load the workbook staging table

1. Run the [workbook loader](00-680138-entact-load-workbook.sql) in `PREVIEW` on the intended target database. It contains the 2,169 reviewed workbook rows, including the approved equipment and description corrections.
2. Set `@ExpectedServer` and `@ExpectedDatabase` from that preview, set `@Action = 'LOAD'`, and run the batch. Confirm `Result = LOADED` or `ALREADY_LOADED` and `AssetRows = 2169`. If a populated table differs from the workbook, the loader stops and preserves its contents.
3. Use the same `dbo.BIG_EM_Assets_Import` table for both phases. It retains the 177 blank price and life pairs from the workbook. November applies the approved $0.00 and one-month values in its plan.

## 1. October disposal

1. Run the October file in `PREVIEW` and save its `WorkCount`, `WorkKeyHash`, and disposal candidate list. The asset keys in `dbo.BIG_EM_Assets_Import` protect the incoming assets from the disposal update. If an incoming key overlaps an existing asset, review the overlap before continuing.
2. With the test instance, database, work count, and hash populated, run `ROLLBACK`. Look for `Phase = DISPOSE` and `Result = ROLLBACK`. Rerun `PREVIEW` to confirm the same candidates are back. If the script flags a declining-balance asset, confirm the fiscal year-end month in Vista and enter the first day of that month in `@FiscalYearEnd`. [Trimble disposal instructions](https://help.trimble.com/doc/vista/vista/job-resources/equipment-management/depreciation/about-disposing-of-assets)
3. To prepare the disposable test database for Phase 2, run a fresh disposal preview and then commit the disposal **in the test database**. An import trial requires the completed October disposal to be present. The disposal rollback trial restores the original state.
4. For production, save an October GL detail baseline, take a fresh preview, enter the approved instance, database, count, and hash, and run `COMMIT` during the after-hours window. Save the result and the disposal `BackupRunId`. Get Kim’s review before the November import commit.

### Kim’s disposal review

- In Vista **Equipment Management → Programs → EM Asset Setup**, check the **Info** and **Schedule** tabs. Use equipment `1477`, asset `900108` as the approved comparison and spot-check other assets from the disposal list.
- Confirm **Month Disposed Of** is `10/26`, schedules have no rows after October 2026, and historical depreciation through October, **Taken**, and **Balance** agree with the baseline.
- Compare the October GL detail to the saved baseline and confirm the phase created no October GL postings. Record Kim’s approval before continuing.

## 2. November import

1. Against the database with disposal complete, run the November file in `PREVIEW`. Confirm `WorkbookRowsInImportScope = 2169`. In the source exceptions grid, the **177** assets with blank purchase price and life should show **$0.00** and **one month** as the planned values. Leave `@BlankCostPolicy = 'IMPORT'` and `@BlankCostLife = 1` for the approved cutover.
2. Resolve any equipment or GL account exceptions, existing asset key conflicts, remaining legacy blank disposals, or legacy November depreciation. Verify the staged descriptions for workbook rows **59, 1316, and 2166**. The ENTACT sample on workbook row **58**, equipment `9999999999`, asset `500046`, was removed separately and should show `INSERT`. On a test copy that still contains the original sample, the import may show `REPLACE` and back up, remove, and recreate it in the same transaction. If Vista requires a `UseResidualVal` value, use the value from a correctly saved new asset in the same Vista build.
3. Enter the test instance, database, work count, and hash from the **import** preview and run `ROLLBACK`. Wait for `Phase = IMPORT` and `Result = ROLLBACK`. Rerun `PREVIEW` to confirm the planned inserts are back. To test recovery from a committed import, run a new preview and commit the import on the disposable test copy after Kim reviews its disposal.
4. In production, take a fresh import preview after Kim approves the October disposal. Set `@KimApprovedDisposal = 1`, enter the approved production instance, database, import count, and hash, then run `COMMIT`. Save the import `BackupRunId` and give Kim the results before November depreciation posting.

### Kim’s import review

- Reconcile the **2,169** workbook records to new inserts, the sample replacement if applicable, and any matching records already in Vista. Confirm asset `500046` has the workbook description. Compare representative assets to the workbook, including purchase price, depreciation life, and GL accounts.
- Confirm the imported assets have **First Month to Depreciate = `11/26`** and a blank **Month Disposed Of**. Check that positive-cost assets have schedules starting in November and no depreciation taken before posting.
- Check that the **177 zero-cost assets** are present with **$0.00 purchase price**, **$0.00 residual value**, **one-month life**, and **$0.00 depreciation**.
- Confirm November depreciation due is limited to the new asset population. Record Kim’s approval before using **EM Depreciation Processing** to post. [Trimble depreciation processing documentation](https://help.trimble.com/doc/vista/vista/job-resources/equipment-management/depreciation/em-depreciation-processing-form)

Both cutover files use the Calculate sequence captured in Bart’s trace. The script calls `vspEMAssetTotals`, `dbo.vspEMDepreciationMain`, then `vspEMAssetTotals` again for each changed asset.

## Recover a committed phase

Each committed phase with changes saves copies of the EM company 1 rows from the asset master (`dbo.bEMDP`) and depreciation schedule (`dbo.bEMDS`). It also saves the affected keys and the values after the phase. A rollback trial rolls those backup tables back with its data changes. Vista’s audit history is retained.

1. If undoing both committed phases, recover **November import first**, then **October disposal**, using each phase’s own `BackupRunId`. Recovering the import alone keeps the October disposal in place.
2. Open the [table recovery script](03-680138-entact-recover-asset-tables.sql) in the database where the phase was committed. Set `@BackupRunId` and `@BackupSchema` from that phase’s final result. Leave `@Action = 'PREVIEW'` and run the whole batch.
3. Verify the phase, affected asset keys, and schedule row count. For disposal recovery, the script restores the recorded disposal months and missing schedule rows. For import recovery, it removes the assets and schedule rows inserted by that run and restores the original sample and its schedule if the run replaced it.
4. Set `@ExpectedServer` and `@ExpectedDatabase` from the recovery preview and run `ROLLBACK` in the test copy to exercise recovery. When the recovery is approved, verify the expected instance and database before running `COMMIT`. Keep the saved recovery tables for reference.
5. If the preview reports later edits, altered retained schedule rows, depreciation already taken, or an incomplete backup set, stop and review the saved copies with the Vista database administrator and accounting. Use this recovery before depreciation posting for the affected assets. [Vista depreciation posting documentation](https://help.trimble.com/doc/vista/vista/job-resources/equipment-management/depreciation/about-depreciation/about-posting-depreciation)

The scripts have passed static SQL checks. The first live disposal, import, and recovery trials belong in the ENTACT Vista test database.
