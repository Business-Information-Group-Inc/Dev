# JF Electric Field Ticket Mock Runbook

## Company 230 mock load results

The full load committed on DNBY in the `Viewpoint` database on December 14, 2026. The converted costs stayed in Job Cost company 230. Every employee-linked cost referenced payroll company 201.

| Verified after commit | Tickets | JCCD cost links |
| --- | ---: | ---: |
| Historical billed with AR-interfaced JB bills | 5,012 | 97,094 |
| Open and unbilled | 1,397 | 17,943 |
| **Total** | **6,409** | **115,037** |

Vista assigned Field Ticket numbers 1 through 6,409. The batch used existing Customer POs and blank Customer POs as applicable. It created zero new POs.

Use RunID `06c9d566-5966-4628-93f4-bbe685f6761b` in the [rollback script](04-Rollback-JF-Field-Tickets.sql). The read-only rollback preview found zero blockers after the load. Rerun the preview with `@Rollback = 0` if an undo is needed because later changes can affect eligibility.

## Owner Job No update results

The Owner Job No update committed on DNBY in company 230 on December 15, 2026. A separate query verified all 6,182 updated values and confirmed that Owner Job No was blank on all 227 held tickets.

| Verified outcome | Tickets |
| --- | ---: |
| Populated from legacy Customer Reference | 5,919 |
| Populated from a work order extracted from the legacy job description | 263 |
| **Total updated** | **6,182** |
| Held because the description contained no recognized work order | 222 |
| Held because the description contained multiple possible work orders | 4 |
| Held because the description pointed to another legacy job | 1 |
| **Total held blank** | **227** |

The [held-ticket workbook](JF-Electric-Field-Tickets-Held-Owner-Job-No.xlsx) lists the legacy job description, any work orders found, and the reason each ticket was held. Use its review columns to record the confirmed work order or the decision to leave Owner Job No blank.

The Field Ticket loaders now set Owner Job No on new tickets during the original insert. The results above record the follow-up update already applied to this mock batch.

The update refreshed the edited tickets in the original rollback journal. The read-only rollback preview reported zero blockers for all 6,409 tickets and 115,037 cost links under the existing RunID.

The steps below document the load procedure. Use `@Apply = 0` when reviewing this completed batch.

## December 30 full refresh

Use the [full refresh script](07-Refresh-JF-Field-Tickets.sql) in `Viewpoint` on the approved cutover server after the final conversion for company 230. It rebuilds the eligible billed and unbilled groups from the current conversion data and cross-references. The refresh stages any missing Customer POs from the current legacy Owner PO values with a blank limit and regular invoicing. It leaves blank POs blank and follows the current Owner Job No source rules.

1. Run with `@Apply = 0`. A clean destination uses `@PriorRunID = NULL`. If the destination contains a single active migration, the preview identifies its RunID and shows what a replacement would remove and create.
2. Review the prior run checks, missing source contracts, new Customer POs, ticket and cost totals, and blanks. The **Cutover refresh plan** must show `CanApply = 1` before applying. Resolve any load or replacement blockers and rerun the preview.
3. In a fresh SSMS connection, set `@PriorRunID` to the exact run being replaced, or leave it `NULL` for a clean destination. Set `@ApprovedPlanHash` to the hex PlanHash from the approved preview, then set `@Apply = 1`. The script recalculates the plan before it removes or inserts records.
4. Verify the **Refresh committed** result against the approved totals. Save the new RunID for [script 04](04-Rollback-JF-Field-Tickets.sql). A replacement records the previous run as rolled back and journals the new tickets, POs, and cost links in the same transaction.

The read-only Mock 4 test projected 6,409 replacement tickets and 115,037 cost links, with 227 Owner Job Nos blank. Use the final preview to establish the December 30 totals.

## What the scripts do

The mock load attaches existing job costs to Field Tickets in company 230 on DNBY. The contract cross-reference identifies the destination contract. The approved cost mapping identifies the exact legacy and converted JCCD cost records to include on each ticket.

**01 — Plan.** The planning script reads the contracts flagged `FT = Y`, compares the legacy data and cross-references with the Vista setup in company 230, and reports gaps in contracts, jobs, templates, and customer POs. It checks the JB bill and cost detail to distinguish previously billed costs, costs pending transfer to Accounts Receivable (AR), and unbilled candidates. It can list the record IDs on each side so we can confirm the matches. This step is read-only.

**03 — Preview and load.** Supply one row per approved ticket group, the matched legacy and converted cost IDs for each group, and any approved customer POs to create. With `@Apply = 0`, the script checks the company, contract, job, billing status, and cost count, then reports each group as `READY`, `HELD`, or `ALREADY PRESENT`. A single unresolved cost holds its entire group. With `@Apply = 1`, Vista assigns a ticket number and attaches the approved converted costs to the ticket. Unbilled tickets start **Open** for approval before the next T&M bill. Historical tickets require separate approval, verified legacy billing detail, and a converted JCCD bill reference that matches an existing JB header already interfaced to AR for the destination contract. The insert fills Owner Job No from the legacy Customer Reference when populated. Otherwise, it uses a single recognized work order from the description of the legacy job identified by the mapped costs. Unresolved work orders are shown in the `Owner Job No preview` result set, and the ticket can load with Owner Job No blank. Save the returned `RunID`, which identifies the journal entries for that load.

**04 — Roll back.** The rollback script uses the `RunID` to find the exact records changed by that load. It first previews the cost links it would clear and the tickets and newly created POs it would remove. Later edits, billing activity, or other use can block the rollback. Review the preview before enabling the undo.

**06 — Backfill Owner Job No on existing tickets.** The [Owner Job No script](06-Update-JF-Field-Ticket-Owner-Job-No.sql) records the standalone update used for tickets already loaded in this mock. Run it with `@Apply = 0` to review that batch. On apply, it verifies the changed values and refreshes the affected rollback journal fingerprints in the same transaction.

## 1. Prepare company 230

1. In DNBY, confirm that `budCrossRefJCContract` identifies the mock contracts with `FT = 'Y'` and `NewJCCo = 230`. Exclude the 114 flagged contracts absent from `CV_Viewpoint_Source` for this mock.
2. Load the destination contracts and approved PM records in company `230`. Create the PM jobs, map the job phases to the correct contract items, and set the billable items and contract default billing type to **T&M** or **Both**. Keep each contract in its current status. For the company 230 mock, the loader can attach costs to Field Tickets on open and hard-closed contracts. Soft-closed contracts follow the soft-close setting in JC Company Parameters. Subsequent T&M billing of a hard-closed contract still requires Vista's hard-close posting setting.
3. Bring the required T&M templates over from the conversion source and assign the agreed template to each destination contract in JB Contract Info. Hold contracts with an unresolved template choice.
4. Confirm the outstanding job splits and phase exceptions in `budCrossRefJCJobCP`. Get the approved old-to-new JCCD cost keys, verified historical JB bill keys, and customer PO settings.

## 2. Run the read-only plan

1. In SSMS, connect to DNBY and select the `Viewpoint` database. Run the entire [planning script](01-Plan-JF-Field-Tickets.sql).
2. Review the destination contract, job, phase, and PO exceptions. Set `@ReviewLegacyJob` to see candidate legacy cost keys for one job. Set `@ReviewDestinationContract` to see the converted cost keys for a company `230` contract. Set `@ReviewLegacyJob = NULL` and set `@ExportAllCandidateKeys = 1` when preparing the full input set.
3. Confirm how historical costs will be grouped using existing AR-interfaced destination bills. Leave pending AR costs and unresolved mappings on hold.

## 3. Build and preview the load

For the full mock population, use the [full-batch script](03-Load-JF-Field-Tickets-Full-Batch.sql) in SSMS with **@Apply = 0**. It includes the approved blank POs for the 34 additional unbilled groups. Review the complete preview before applying the ready groups.

For the prepared company 230 batch, run the [first-batch script](03-Load-JF-Field-Tickets-First-Batch.sql) in SSMS with **@Apply = 0**. It includes the scoped Customer POs from the legacy Owner PO field, with a blank limit and Separate Invoice set to No. Groups with an empty Owner PO keep the Customer PO blank. On contract 2721004.00, the loader uses the existing P3130383 Customer PO for tickets whose legacy Owner PO says Changed to P3130383. Historical finalization is enabled for this batch so the preview includes both historical and unbilled groups. Review the preview before using the apply and rollback steps below.

1. Open the [journal-enabled load script](03-Load-Ready-JF-Field-Tickets-With-Journal.sql). Keep `@TargetJCCo = 230` and `@Apply = 0`. Fill in the three input tables below.

   - `#JFFTPO` — Approved destination POs, including the limit and separate-invoice choice.
   - `#JFFTTicket` — One row per approved ticket group. Keep each `GroupCode` stable across reruns and supply `ExpectedCostRows`. Use `U` for eligible unbilled costs and `B` for historical costs with a verified destination bill. Use `AllowPOOverride = 1` only for a confirmed blank or changed PO.
   - `#JFFTCostInput` — One approved legacy JCCD key and destination JCCD key per cost row, assigned to its ticket group. The loader verifies converted cost types against budCrossRefJCCostTypes using New Phase Group plus 200.

2. Run the entire batch. Review the `READY`, `HELD`, and `ALREADY PRESENT` rows. Check the `Owner Job No preview` for the proposed work order and the reason for each unresolved value. A held cost holds the whole ticket group. When `@FinalizeHistorical = 0`, new historical groups remain held while eligible unbilled groups can proceed.

## 4. Apply and reconcile

1. For an approved historical load with verified destination bill links, set `@FinalizeHistorical = 1` and rerun the preview with `@Apply = 0`. Once the preview for the intended batch is approved, set `@Apply = 1` and rerun it.
2. Save the returned `RunID` and the applied and reconciled result sets. Compare the results with the approved PO, ticket, and cost counts.
3. After reconciliation, the client can approve the unbilled tickets in Vista and include them when initializing the next T&M bill.

## 5. Roll back if needed

1. Open the [rollback script](04-Rollback-JF-Field-Tickets.sql) on the same DNBY database. Use `@RunID = NULL` to list journaled runs if needed. Set the specific `@RunID`, leave `@Rollback = 0`, and review the preview.
2. If there are zero blockers, set `@Rollback = 1` and rerun. Verify the result counts for cleared cost links, removed tickets and POs, and any restored ticket-number setting.
3. If the preview finds later edits, billing activity, or other use, stop and review the blockers before taking further action.
