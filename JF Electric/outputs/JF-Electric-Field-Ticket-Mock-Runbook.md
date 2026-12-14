# JF Electric Field Ticket Mock Runbook

## 1. Prepare company 230

1. In DNBY, confirm that `budCrossRefJCContract` identifies the mock contracts with `FT = 'Y'` and `NewJCCo = 230`. Exclude the 114 flagged contracts absent from `CV_Viewpoint_Source` for this mock.
2. Load the destination contracts and approved PM records in company `230`. Create the PM jobs, map the job phases to the correct contract items, and set the billable items and contract default billing type to **T&M** or **Both**.
3. Bring the required T&M templates over from the conversion source and assign the agreed template to each destination contract in JB Contract Info. Hold contracts with an unresolved template choice.
4. Confirm the outstanding job splits and phase exceptions in `budCrossRefJCJobCP`. Get the approved old-to-new JCCD cost keys, verified historical JB bill keys, and customer PO settings.

## 2. Run the read-only plan

1. In SSMS, connect to DNBY and select the `Viewpoint` database. Run the entire [planning script](01-Plan-JF-Field-Tickets.sql).
2. Review the destination contract, job, phase, and PO exceptions. Set `@ReviewLegacyJob` to see candidate legacy cost keys for one job. Set `@ReviewDestinationContract` to see the converted cost keys for a company `230` contract. Set `@ReviewLegacyJob = NULL` and set `@ExportAllCandidateKeys = 1` when preparing the full input set.
3. Confirm how historical costs will be grouped using existing AR-interfaced destination bills. Leave pending AR costs and unresolved mappings on hold.

## 3. Build and preview the load

1. Open the [journal-enabled load script](03-Load-Ready-JF-Field-Tickets-With-Journal.sql). Keep `@TargetJCCo = 230` and `@Apply = 0`. Fill in the three input tables below.

   - `#JFFTPO` — Approved destination POs, including the limit and separate-invoice choice.
   - `#JFFTTicket` — One row per approved ticket group. Keep each `GroupCode` stable across reruns and supply `ExpectedCostRows`. Use `U` for eligible unbilled costs and `B` for historical costs with a verified destination bill. Use `AllowPOOverride = 1` only for a confirmed blank or changed PO.
   - `#JFFTCostInput` — One approved legacy JCCD key and destination JCCD key per cost row, assigned to its ticket group.

2. Run the entire batch. Review the `READY`, `HELD`, and `ALREADY PRESENT` rows. A held cost holds the whole ticket group. When `@FinalizeHistorical = 0`, new historical groups remain held while eligible unbilled groups can proceed.

## 4. Apply and reconcile

1. For an approved historical load with verified destination bill links, set `@FinalizeHistorical = 1` and rerun the preview with `@Apply = 0`. Once the preview for the intended batch is approved, set `@Apply = 1` and rerun it.
2. Save the returned `RunID` and the applied and reconciled result sets. Compare the results with the approved PO, ticket, and cost counts.
3. After reconciliation, the client can approve the unbilled tickets in Vista and include them when initializing the next T&M bill.

## 5. Roll back if needed

1. Open the [rollback script](04-Rollback-JF-Field-Tickets.sql) on the same DNBY database. Use `@RunID = NULL` to list journaled runs if needed. Set the specific `@RunID`, leave `@Rollback = 0`, and review the preview.
2. If there are zero blockers, set `@Rollback = 1` and rerun. Verify the result counts for cleared cost links, removed tickets and POs, and any restored ticket-number setting.
3. If the preview finds later edits, billing activity, or other use, stop and review the blockers before taking further action.
