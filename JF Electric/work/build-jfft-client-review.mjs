import assert from "node:assert/strict";
import fs from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { SpreadsheetFile, Workbook } from "@oai/artifact-tool";

const working = path.dirname(fileURLToPath(import.meta.url));
const remaining = process.argv.includes("--remaining");
const dataFile = remaining ? "jfft-partial-readiness.json" : "jfft-client-plan.json";
const outputName = remaining
  ? "JF-Electric-Field-Ticket-Remaining-Items.xlsx"
  : "JF-Electric-Field-Ticket-Cross-Reference-Review.xlsx";
const results = JSON.parse(await fs.readFile(path.join(working, dataFile), "utf8"));
const byLabel = new Map(results.map((result) => [result.label, result.rows]));
function rows(label) {
  assert(byLabel.has(label), `Missing checked result set: ${label}`);
  return byLabel.get(label);
}
function code(value) {
  if (value === null || value === undefined) return null;
  return String(value).trim() || null;
}
const key = (...fields) => fields.map(code).join("|");
const sum = (records, field) => records.reduce((n, record) => n + (record[field] || 0), 0);
const numberText = (number) => number.toLocaleString("en-US");
const countUnique = (records, identify) => new Set(records.map(identify)).size;
const dateValue = (value) => value ? Date.parse(value.slice(0, 10) + "T00:00:00Z") / 86400000 + 25569 : null;

const dest = rows("04 Destination contract job ticket and PO readiness");
const templateOptions = rows("04 Imported contract templates");
const pmJobs = rows("Client destination PM jobs");
const contractScope = rows("Client contract scope");
const jobXref = rows("Client job cross-references");
const phaseXref = rows("Client phase cross-references");
const poSetup = rows("Candidate PO setup").filter((record) => record.POState !== "PRESENT");
const blankPO = rows("Client blank POs");
const pendingBills = rows("Client pending AR bills");
const billGroups = rows("Historical source bill groups");
const pendingGroups = billGroups.find((record) => record.BillEvidence === "PENDING AR")?.JobBillGroups ?? 0;
const unbilledGroups = rows("03 Unbilled candidate size before target reconciliation")[0].CandidateJobGroups;
const historicalGroups = billGroups.find((record) => record.BillEvidence === "AR INTERFACED")?.JobBillGroups ?? 0;
const targetBills = rows("04 Target billing rows for the mapped contracts")[0].TargetBills;

const missingDest = dest.filter((record) => !record.DestinationContractKey).length;
const conflictingTemplates = dest.filter((record) => record.MapTemplateCount > 1).length;
const missingScope = contractScope.filter((record) => record.Finding === "Flagged contract missing from source snapshot").length;
const otherScope = contractScope.length - missingScope;
const noJobMap = jobXref.filter((record) => record.Finding === "Job or phase cross-reference missing").length;
const differentJobMap = jobXref.filter((record) => record.Finding === "Job or phase map points to a different destination").length;
const phaseCount = countUnique(phaseXref, (record) => key(record.OldJCCo, record.OldJob, record.OldPhase));
const missingPhase = countUnique(phaseXref.filter((r) => r.Finding === "Phase mapping missing"),
  (record) => key(record.OldJCCo, record.OldJob, record.OldPhase));
const differentPhase = countUnique(phaseXref.filter((r) => r.Finding === "Phase map points to a different destination"),
  (record) => key(record.OldJCCo, record.OldJob, record.OldPhase));
const reviewedJobs = rows("06 Legacy job availability")[0].LegacyJobs;
const flaggedContracts = rows("06 Legacy job availability")[0].LegacyContracts;
const previewRecord = remaining
  ? JSON.parse(await fs.readFile(path.join(working, "jfft-partial-empty-test.json"), "utf8"))[0].rows[0]
  : null;
if (remaining) {
  assert.equal(previewRecord.ApplyMode, false);
  assert.equal(previewRecord.FlaggedDestinationContracts, dest.length);
  assert.equal(previewRecord.FlaggedDestinationContracts - previewRecord.ExistingFlaggedDestinationContracts, missingDest);
}
assert.equal(sum(dest, "SourceContracts"), flaggedContracts);
assert.equal(sum(pmJobs, "LegacyJobs"), reviewedJobs);
assert.equal(countUnique(jobXref, (record) => key(record.OldJCCo, record.OldJob)), noJobMap + differentJobMap);
assert.equal(missingScope, rows("06 Legacy job availability")[0].ContractsWithoutSourceJobs);
assert.equal(sum(pendingBills, "LegacyJobs"), pendingGroups);
assert.equal(sum(dest, "SourceContractsWithBlankPO"), missingScope + blankPO.length);
assert.equal(sum(dest, "MissingLegacyPOs"), poSetup.filter((record) => record.POState === "MISSING").length);

const book = Workbook.create();
const bodyFont = "Aptos";
const palette = { ink: "#18334A", body: "#1D2B36", muted: "#4E6374", dark: "#234762", input: "#FFF2CC", rule: "#D7E1E8" };
const spec = (name, width, format = null, edit = false) => ({ name, width, format, edit });
const id = (name, width = 117) => spec(name, width, "@");
const integer = (name, width = 94) => spec(name, width, "#,##0");
const reply = (name = "Client response", width = 220, format = "@") => spec(name, width, format, true);
const placed = [];

function sheet(name, subtitle, columns, data, { bodyHeight = 23, previewRows = 10, note = null } = {}) {
  const tab = book.worksheets.add(name);
  tab.showGridLines = false;
  const columnCount = columns.length;
  const headingIndex = 4;
  const height = Math.max(1, data.length);
  columns.forEach((column, i) => {
    tab.getRangeByIndexes(0, i, 1, 1).format.columnWidthPx = column.width;
  });
  tab.getRangeByIndexes(0, 0, 1, columnCount).format.rowHeightPx = 10;
  tab.getRange("A2").values = [[name === "Review"
    ? remaining ? "JF Electric Field Ticket load remaining items" : "JF Electric Field Ticket cross-reference review"
    : name]];
  tab.getRange("A2").format.font.name = bodyFont;
  tab.getRange("A2").format.font.size = 16;
  tab.getRange("A2").format.font.bold = true;
  tab.getRange("A2").format.font.color = palette.ink;
  tab.getRangeByIndexes(1, 0, 1, columnCount).format.rowHeightPx = 29;
  tab.getRange("A3").values = [[subtitle]];
  tab.getRange("A3").format.font.name = bodyFont;
  tab.getRange("A3").format.font.size = 10;
  tab.getRange("A3").format.font.italic = true;
  tab.getRange("A3").format.font.color = palette.muted;
  tab.getRangeByIndexes(2, 0, 1, columnCount).format.rowHeightPx = 22;
  tab.getRangeByIndexes(3, 0, 1, columnCount).format.borders = { top: { style: "thin", color: palette.rule } };
  tab.getRangeByIndexes(3, 0, 1, columnCount).format.rowHeightPx = 8;

  const heading = tab.getRangeByIndexes(headingIndex, 0, 1, columnCount);
  heading.values = [columns.map((column) => column.name)];
  const body = tab.getRangeByIndexes(headingIndex + 1, 0, height, columnCount);
  if (data.length) body.values = data;
  const table = tab.tables.add(`A5:${String.fromCharCode(64 + columnCount)}${headingIndex + height + 1}`, true,
    "Review" + name.replaceAll(/[^A-Za-z0-9]/g, ""));
  table.style = "TableStyleLight9";
  table.showFilterButton = true;
  heading.format = {
    fill: palette.dark, font: { name: bodyFont, size: 10, color: "#FFFFFF", bold: true },
    verticalAlignment: "center", horizontalAlignment: "center", wrapText: true,
  };
  heading.format.rowHeightPx = 35;
  const compact = data.length > 1000;
  if (!compact) {
    body.format = {
      font: { name: bodyFont, size: 10, color: palette.body },
      verticalAlignment: "center", wrapText: true,
    };
    body.format.rowHeightPx = bodyHeight;
  }
  columns.forEach((column, index) => {
    if (compact) {
      if (column.edit) {
        const inputHeader = tab.getRangeByIndexes(headingIndex, index, 1, 1);
        inputHeader.format.fill = palette.input;
        inputHeader.format.font.color = palette.ink;
        if (column.name === "Confirmed job" || column.name === "Confirmed phase") {
          tab.getRangeByIndexes(headingIndex + 1, index, height, 1).setNumberFormat("@");
        }
      }
      return;
    }
    const content = tab.getRangeByIndexes(headingIndex + 1, index, height, 1);
    if (column.format) content.setNumberFormat(column.format);
    if (column.format && column.format !== "@") content.format.horizontalAlignment = "right";
    if (column.edit) content.format.fill = palette.input;
  });
  if (name !== "Review") tab.freezePanes.freezeRows(headingIndex + 1);
  else tab.tabColor = palette.dark;
  if (note) {
    const extra = tab.getCell(headingIndex + height + 3, 0);
    extra.values = [[note]];
    extra.format.font.name = bodyFont;
    extra.format.font.size = 10;
    extra.format.font.color = palette.muted;
  }
  placed.push({ name, previewRows: Math.min(previewRows, headingIndex + 1 + height), columnCount });
  console.log(`Prepared ${name} (${data.length} rows)`);
}

sheet("Review", remaining
  ? "DNBY partial-load preview  •  December 13, 2026  •  Reply in the yellow columns or return an approved cross-reference file."
  : "DNBY planning run  •  December 13, 2026  •  Enter decisions in the yellow cells or return an approved cross-reference file.",
  [spec("Decision needed", 248), integer("Items", 86), spec("Unit", 107), spec("What to confirm", 480), reply("Client response", 244)],
  [
    ...(remaining ? [["Ready to insert at this check", previewRecord.ReadyTickets + previewRecord.ReadyPOs, "Tickets and POs",
      `${previewRecord.ExistingFlaggedDestinationContracts} of ${previewRecord.FlaggedDestinationContracts} mapped contracts exist in DNBY. The items below are awaiting setup or decisions.`, null]] : []),
    ["Destination contract setup", missingDest, "Contracts", `Confirm when the ${missingDest} missing company 130 contracts will be set up. See Destination Contracts.`, null],
    ["T&M template selection", conflictingTemplates, "Contracts", "Choose one template for each contract that lists multiple options. Confirm a replacement or setup for AmOHUGnoPD.", null],
    ["PM job numbers", pmJobs.length, "PM job slots", "Provide the final company 130 job number for each contract and PM combination. See PM Jobs.", null],
    ["Job cross-reference", jobXref.length, "Legacy jobs", `${numberText(differentJobMap)} point to a different destination and ${numberText(noJobMap)} have no job mapping. Confirm the company 130 destination or provide a rule.`, null],
    ["Cost-bearing phase cross-reference", phaseCount, "Job / phase pairs", `${numberText(differentPhase)} point elsewhere and ${numberText(missingPhase)} have no phase map. Provide destination phases or approve a mapping rule.`, null],
    ["Flagged contracts missing from snapshot", missingScope, "Contracts", "Provide the missing source records or confirm which contracts to exclude. See Contract Scope.", null],
    ["Field Ticket scope differences", otherScope, "Contracts", "Confirm the marked scope exceptions, including contracts that fall outside the original open T&M criteria or lack a positive Field Ticket flag.", null],
    ["Customer PO setup", poSetup.length, "Contract / PO pairs", "Confirm the PO references, limits, and whether each PO bills separately.", null],
    ["Blank legacy PO", blankPO.length, "Contracts", "Provide a PO or confirm that the tickets may be created without a PO.", null],
    ["Historical billing treatment", historicalGroups, "Source job / bill groups", `Confirm the historical bill references or consolidation rule. The destination contracts currently have ${targetBills} JB bills.`, null],
    [remaining ? "Unbilled costs awaiting matching" : "Eligible unbilled tickets", unbilledGroups, "Source jobs",
      remaining ? "Provide the destination cost keys or conversion matching rule. Approved tickets can then be picked up on the next T&M bill."
        : "Confirm the new billing process. JB can pick up eligible tickets after approval when the next T&M bill is created.", null],
    ["Pending AR bills", pendingBills.length, "Bill / contract pairs", "Confirm whether each listed bill has since interfaced, was canceled, or should stay on hold.", null],
  ], { bodyHeight: 47, previewRows: 21,
    note: remaining
      ? "Source groups are planning counts. Final ticket counts depend on destination mappings and the agreed billing grouping."
      : "Scope counts overlap. The planning run used the FT = Y contract cross-reference and the source snapshot available on DNBY." });

sheet("Destination Contracts", "Confirm the company 130 setup and the T&M template for each destination contract.",
  [id("Destination company", 102), id("Destination contract", 125), integer("Legacy contracts"), integer("Legacy jobs"),
    spec("Contract setup", 119), spec("Templates on cross-reference", 332), reply("Approved T&M template", 165), reply("Setup date or notes", 220)],
  dest.map((record) => {
    const options = templateOptions.filter((t) => key(t.NewJCCo, t.NewContract) === key(record.NewJCCo, record.NewContract));
    const text = options.map((t) => t.CrosswalkJBTemplate
      ? t.CrosswalkJBTemplate + (t.MatchesInTargetCompany ? "" : " (missing in target company)")
      : "(blank on cross-reference)").join(", ");
    return [code(record.NewJCCo), code(record.NewContract), record.SourceContracts, record.SourceJobs,
      record.DestinationContractKey ? "Exists" : "Missing", text, null, null];
  }), { bodyHeight: 40 });

sheet("PM Jobs", "Provide the final destination job for each contract and mapped PM.",
  [id("Destination company", 108), id("Destination contract", 127), id("Legacy PM", 100),
    id("Mapped PM", 100), integer("Legacy jobs"), integer("Matching jobs in DNBY", 129),
    reply("Confirmed destination job", 173), reply()],
  pmJobs.map((r) => [code(r.NewJCCo), code(r.NewContract), code(r.LegacyPM), code(r.MappedProjectMgr),
    r.LegacyJobs, r.CurrentJobsForMappedPM, null, null]));

sheet("Contract Scope", "Confirm scope where the Field Ticket flag, source records, or original selection criteria need review.",
  [id("Legacy company", 95), id("Legacy customer", 100), id("Legacy contract"), id("Mapped company", 99),
    id("Mapped contract"), spec("Finding", 390), reply("Include, exclude, or supply source", 229), reply()],
  contractScope.map((r) => [code(r.OldJCCo), code(r.LegacyCustomer), code(r.OldContract), code(r.ContractMapCompany),
    code(r.ContractMapContract), r.Finding, null, null]));

sheet("Job Cross-Reference", "The contract map gives the expected company and contract. Confirm the final job or provide a mapping rule.",
  [id("Legacy contract"), id("Legacy job"), id("Legacy PM", 93), id("Expected company", 100),
    id("Expected contract", 118), id("Current map company", 100), id("Current map contract", 120),
    id("Current map job", 120), integer("Cost phases", 85), spec("Finding", 310),
    reply("Confirmed job", 120), reply()],
  jobXref.map((r) => [code(r.OldContract), code(r.OldJob), code(r.LegacyPM), code(r.ContractMapCompany),
    code(r.ContractMapContract), code(r.PhaseMapCompany), code(r.PhaseMapContract), code(r.PhaseMapJob),
    r.CostPhases, r.Finding, null, null]));

sheet("Phase Cross-Reference", "Billed and eligible unbilled costs only. Provide the destination job and phase or an approved mapping rule.",
  [id("Legacy contract"), id("Legacy job"), id("Legacy phase"), id("Expected company", 100),
    id("Expected contract"), id("Current map company", 100), id("Current map contract"),
    id("Current map job"), id("Current map phase"), spec("Finding", 280),
    reply("Confirmed job", 118), reply("Confirmed phase", 126), reply()],
  phaseXref.map((r) => [code(r.OldContract), code(r.OldJob), code(r.OldPhase), code(r.ContractMapCompany),
    code(r.ContractMapContract), code(r.PhaseMapCompany), code(r.PhaseMapContract), code(r.PhaseMapJob),
    code(r.PhaseMapPhase), r.Finding, null, null, null]));

sheet("Customer POs", "For each reference, confirm the PO, limit and separate-invoice choice. For blanks, supply a PO or confirm it may stay blank.",
  [spec("Finding", 156), id("Destination company", 105), id("Destination contract", 125), id("Legacy contract"),
    id("Source customer PO", 145), integer("Legacy contracts", 104), reply("Confirmed customer PO", 146),
    reply("Separate invoice Y/N", 129), reply("Approved PO limit", 120, "#,##0.00"), reply()],
  [
    ...poSetup.map((r) => [r.POState === "INACTIVE" ? "Inactive in DNBY" : "PO setup missing", code(r.NewJCCo),
      code(r.NewContract), null, code(r.CustomerPO), r.LegacyContracts, null, null, null, null]),
    ...blankPO.map((r) => ["Legacy PO blank", code(r.NewJCCo), code(r.NewContract), code(r.OldContract),
      null, 1, null, null, null, null]),
  ]);

sheet("Pending AR Bills", "Confirm whether these legacy bills have reached AR, were canceled, or should stay on hold.",
  [id("Legacy bill company", 106), spec("Legacy bill month", 120, "mmm yyyy"), id("Legacy bill number", 122),
    id("Destination company", 111), id("Destination contract", 133), integer("Legacy jobs"),
    integer("Cost rows"), reply("Bill disposition", 164), reply()],
  pendingBills.map((r) => [code(r.LegacyBillCompany), dateValue(r.LegacyBillMonth), code(r.LegacyBillNumber),
    code(r.ContractMapCompany), code(r.ContractMapContract), r.LegacyJobs, r.CostRows, null, null]));

await book.recalculate();
console.log("Exporting workbook");
const artifact = await SpreadsheetFile.exportXlsx(book);
await artifact.save(path.join(working, outputName));
for (const item of placed) {
  const address = `A1:${String.fromCharCode(64 + item.columnCount)}${item.previewRows}`;
  const preview = await book.render({ sheetName: item.name, range: address, scale: 1 });
  await fs.writeFile(path.join(working, `preview-ft-${remaining ? "remaining-" : ""}${item.name.replaceAll(" ", "-")}.png`),
    new Uint8Array(await preview.arrayBuffer()));
}
console.log(JSON.stringify({ flaggedContracts, reviewedJobs, missingDest, conflictingTemplates, missingScope, otherScope,
  noJobMap, differentJobMap, phaseCount, missingPhase, differentPhase, phaseExceptionRows: phaseXref.length, poSetup: poSetup.length,
  blankPO: blankPO.length, historicalGroups, unbilledGroups, pendingBills: pendingBills.length, pendingGroups,
  readyTickets: previewRecord?.ReadyTickets, readyPOs: previewRecord?.ReadyPOs }));
