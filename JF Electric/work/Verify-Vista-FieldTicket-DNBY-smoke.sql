/*
    JF Electric Field Ticket Verification
    DNBY / Viewpoint

    Open in SSMS with Viewpoint selected and run the entire batch.
    The default trace is company 130, job 2000000.01. To reproduce the
    AR-interfaced example, use job 2630266.00 and set both months to 2026-07-01.
    Month parameters filter JCCD posting months. JB can be in a different month.

    This batch reads Vista tables and writes only to session-local #temp tables.
    Any destination entered below is used for a preview. The proposed groups do
    not allocate Field Ticket numbers or change billing or ticket statuses.

    Native references verified on DNBY:
      dbo.btJBIJu, dbo.btJCCDu, dbo.JBTMBillLineTickets,
      dbo.vspJCContractCostList, dbo.vspJCCDChangeFieldTicket, dbo.bspJBTandMInit.
*/

SET NOCOUNT ON;

DECLARE @TraceJCCo int = 130;
DECLARE @TraceJob varchar(128) = '2630266.00';
DECLARE @FirstCostMonth date = '20260701';
DECLARE @LastCostMonth date = '20260701';
DECLARE @DisplayRows int = 50;
DECLARE @ShowNativeDefinitions bit = 1;
DECLARE @ShowLegacyCrosswalk bit = 1;

-- Optional destination from your verified contract and PM job crosswalk.
DECLARE @TargetJCCo int = NULL;
DECLARE @TargetContract varchar(128) = NULL;
DECLARE @TargetJob varchar(128) = NULL;

IF DB_NAME() <> N'Viewpoint'
    THROW 50000, 'Select the Viewpoint database in SSMS and run the entire batch.', 1;
IF @TraceJCCo IS NULL OR NULLIF(LTRIM(RTRIM(@TraceJob)), '') IS NULL
    THROW 50001, 'Enter a JC company and an exact Vista job code.', 1;
IF @FirstCostMonth > @LastCostMonth
    THROW 50002, 'The first cost month must precede or equal the last cost month.', 1;
IF @DisplayRows IS NULL OR @DisplayRows NOT BETWEEN 1 AND 500
    THROW 50003, 'Set the detail display limit between 1 and 500 rows.', 1;

/* 1. Identify the verified objects and keys. */

SELECT '01A SQL scope' AS ResultSet, DB_NAME() AS CatalogName,
       @TraceJCCo AS TraceJCCo, @TraceJob AS TraceJob,
       @FirstCostMonth AS FirstCostMonth, @LastCostMonth AS LastCostMonth,
       OBJECT_ID(N'dbo.JCFT', 'V') AS JCFTViewId,
       OBJECT_ID(N'dbo.vJCFT', 'U') AS JCFTTableId;

SELECT '01B Unique index keys' AS ResultSet, o.name AS ObjectName, i.name AS IndexName,
       i.is_primary_key, ic.key_ordinal, c.name AS KeyColumn
FROM sys.objects AS o
JOIN sys.indexes AS i ON i.object_id = o.object_id
JOIN sys.index_columns AS ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
WHERE o.schema_id = SCHEMA_ID(N'dbo')
  AND o.name IN ('bJCCD','bJBIJ','bJBID','bJBIN','vJCFT','vJCCMPO','budCrossRefContracts')
  AND i.is_unique = 1 AND i.is_disabled = 0 AND ic.key_ordinal > 0
ORDER BY o.name, i.is_primary_key DESC, i.name, ic.key_ordinal;

SELECT '01C Ticket foreign key' AS ResultSet, fk.name AS ForeignKey,
       OBJECT_NAME(fk.parent_object_id) AS CostTable, cost.name AS CostColumn,
       OBJECT_NAME(fk.referenced_object_id) AS TicketTable, ticket.name AS TicketColumn,
       fk.is_disabled, fk.is_not_trusted
FROM sys.foreign_keys AS fk
JOIN sys.foreign_key_columns AS fc ON fc.constraint_object_id = fk.object_id
JOIN sys.columns AS cost ON cost.object_id = fc.parent_object_id AND cost.column_id = fc.parent_column_id
JOIN sys.columns AS ticket ON ticket.object_id = fc.referenced_object_id AND ticket.column_id = fc.referenced_column_id
WHERE fk.parent_object_id = OBJECT_ID(N'dbo.bJCCD')
  AND fk.referenced_object_id = OBJECT_ID(N'dbo.vJCFT');

IF @ShowNativeDefinitions = 1
    SELECT '01D Native SQL definitions' AS ResultSet, o.name AS ObjectName, m.definition
    FROM sys.objects AS o
    JOIN sys.sql_modules AS m ON m.object_id = o.object_id
    WHERE o.schema_id = SCHEMA_ID(N'dbo')
      AND o.name IN ('btJBIJu','btJCCDu','JBTMBillLineTickets','vspJCContractCostList',
                     'vspJCCDChangeFieldTicket','bspJBTandMInit')
    ORDER BY o.name;

/* 2. Read the selected cost rows. Invoice dates are deliberately left unfiltered. */

DROP TABLE IF EXISTS #FTDNBYCost;
SELECT c.KeyID AS CostKeyID, c.JCCo, c.Job, j.Contract, c.Phase, c.CostType, c.Mth, c.CostTrans,
       c.Source, c.JCTransType, c.ReversalStatus, c.ActualCost, c.JBBillStatus, c.JBBillMonth,
       c.JBBillNumber, c.JCFTKeyID, cm.DefaultBillType, t.Template, t.IncludePOReceipts
INTO #FTDNBYCost
FROM dbo.bJCCD AS c
LEFT JOIN dbo.bJCJM AS j ON j.JCCo = c.JCCo AND j.Job = c.Job
LEFT JOIN dbo.bJCCM AS cm ON cm.JCCo = j.JCCo AND cm.Contract = j.Contract
LEFT JOIN dbo.bJBTM AS t ON t.JBCo = cm.JCCo AND t.Template = cm.JBTemplate
WHERE c.JCCo = @TraceJCCo AND c.Job = @TraceJob
  AND (@FirstCostMonth IS NULL OR c.Mth >= @FirstCostMonth)
  AND (@LastCostMonth IS NULL OR c.Mth <= @LastCostMonth)
OPTION (RECOMPILE);

SELECT '02 Cost scope' AS ResultSet, COUNT_BIG(*) AS CostRows, SUM(ActualCost) AS ActualCost,
       MIN(Mth) AS FirstPostingMonth, MAX(Mth) AS LastPostingMonth
FROM #FTDNBYCost;

/* 3. Resolve JB and JCFT using the joins verified on DNBY.

    bJCCD (JCCo, Mth, CostTrans) -> bJBIJ (JBCo, JCMonth, JCTrans).
    bJCCD (JCCo, JBBillMonth, JBBillNumber) identifies the current header.
    bJBIJ (JBCo, BillMonth, BillNumber, Line, Seq) -> bJBID detail.
    bJCCD.JCFTKeyID -> vJCFT.KeyID, independently of the billing status.
*/

DROP TABLE IF EXISTS #FTDNBYTrace;
SELECT c.*, h.KeyID AS BillHeaderKeyID, h.JBCo, h.ARTrans,
       bridge.BridgeRows, bridge.MatchingBillLineRows,
       f.KeyID AS ResolvedTicketKeyID, f.FieldTicket, f.JCCo AS TicketJCCo,
       f.Contract AS TicketContract, f.TicketJob, f.Status AS TicketStatus,
       f.JBBillMonth AS TicketBillMonth, f.JBBillNumber AS TicketBillNumber,
       po.KeyID AS ResolvedCustomerPOKeyID, state.Outcome
INTO #FTDNBYTrace
FROM #FTDNBYCost AS c
LEFT JOIN dbo.bJBIN AS h ON h.JBCo = c.JCCo AND h.BillMonth = c.JBBillMonth
   AND h.BillNumber = c.JBBillNumber AND h.Contract = c.Contract AND h.BillType IN ('T','B')
LEFT JOIN dbo.vJCFT AS f ON f.KeyID = c.JCFTKeyID
LEFT JOIN dbo.vJCCMPO AS po ON po.JCCo = f.JCCo AND po.Contract = f.Contract AND po.CustomerPO = f.CustomerPO
OUTER APPLY (
    SELECT COUNT_BIG(*) AS BridgeRows,
           COUNT_BIG(CASE WHEN d.KeyID IS NOT NULL THEN 1 END) AS MatchingBillLineRows
    FROM dbo.bJBIJ AS b
    LEFT JOIN dbo.bJBID AS d ON d.JBCo = b.JBCo AND d.BillMonth = b.BillMonth
        AND d.BillNumber = b.BillNumber AND d.Line = b.Line AND d.Seq = b.Seq
        AND b.BillStatus = 1
        AND b.BillMonth = h.BillMonth AND b.BillNumber = h.BillNumber
    WHERE b.JBCo = c.JCCo AND b.JCMonth = c.Mth AND b.JCTrans = c.CostTrans
) AS bridge
CROSS APPLY (VALUES (CASE
    WHEN c.JBBillStatus = '2' AND bridge.MatchingBillLineRows = 0 THEN 'NON-BILLABLE'
    WHEN c.JBBillStatus = '1' AND bridge.BridgeRows = 1 AND bridge.MatchingBillLineRows = 1
        THEN CASE WHEN h.ARTrans IS NOT NULL THEN 'BILLED' ELSE 'PENDING AR' END
    WHEN ISNULL(c.JBBillStatus,'0') = '0' AND c.JBBillMonth IS NULL
        AND ISNULL(c.JBBillNumber,0) = 0 AND bridge.BridgeRows = 0
        AND c.Template IS NOT NULL AND c.DefaultBillType IN ('T','B')
        THEN CASE WHEN c.Source IN ('AP Entry','JC CostAdj','EMRev','PR Entry','JC MatUse',
                                   'MS Tickets','IN MatlOrd','AR Receipt','SM WorkOrd',
                                   CASE c.IncludePOReceipts WHEN 'Y' THEN 'PO Receipt' END)
                  THEN 'UNBILLED - TICKETABLE SOURCE' ELSE 'OUTSIDE TICKET SOURCES' END
    ELSE 'REVIEW'
END)) AS state(Outcome);

SELECT '03A Reconciliation' AS ResultSet, Outcome, COUNT_BIG(*) AS CostRows,
       SUM(ActualCost) AS ActualCost, COUNT_BIG(JCFTKeyID) AS CostsWithTicketReference,
       COUNT_BIG(ResolvedTicketKeyID) AS CostsWithResolvedTicket,
       COUNT_BIG(DISTINCT ResolvedTicketKeyID) AS ExistingTickets
FROM #FTDNBYTrace GROUP BY Outcome ORDER BY Outcome;

SELECT TOP (@DisplayRows) '03B Cost, bill, and ticket detail' AS ResultSet, *
FROM #FTDNBYTrace
ORDER BY CASE WHEN Outcome IN ('REVIEW','PENDING AR','NON-BILLABLE') THEN 0
              WHEN Outcome = 'BILLED' THEN 1 ELSE 2 END, Mth, CostTrans, CostKeyID;

SELECT '03C Ticket reference exceptions' AS ResultSet,
       COUNT_BIG(CASE WHEN JCFTKeyID IS NOT NULL AND ResolvedTicketKeyID IS NULL THEN 1 END) AS MissingTicketRows,
       COUNT_BIG(CASE WHEN ResolvedTicketKeyID IS NOT NULL
                      AND (Contract IS NULL OR TicketJCCo <> JCCo OR TicketContract <> Contract)
                      THEN 1 END) AS CompanyOrContractMismatches,
       COUNT_BIG(CASE WHEN Outcome IN ('BILLED','PENDING AR') AND ResolvedTicketKeyID IS NOT NULL
                      AND (TicketBillMonth IS NULL OR TicketBillMonth <> JBBillMonth
                           OR TicketBillNumber IS NULL OR TicketBillNumber <> JBBillNumber)
                      THEN 1 END) AS TicketBillMismatches
FROM #FTDNBYTrace;

/* 4. Preview one group per original job and qualifying bill, plus one unbilled
      group per original job. Verify a supplied target against JCJM. The target
      job is context for the costs and need not be set on the ticket header.
      T&M initialization has additional date, ticket approval, and bill-item rules.
*/

DECLARE @TargetMatches bigint = NULL;
IF @TargetJCCo IS NOT NULL AND @TargetContract IS NOT NULL AND @TargetJob IS NOT NULL
    SELECT @TargetMatches = COUNT_BIG(*) FROM dbo.bJCJM
    WHERE JCCo = @TargetJCCo AND Contract = @TargetContract AND Job = @TargetJob;

SELECT '04A Destination check' AS ResultSet, @TargetJCCo AS TargetJCCo,
       @TargetContract AS TargetContract, @TargetJob AS TargetJob, @TargetMatches AS JCJMMatches;

;WITH Candidate AS (
    SELECT JCCo, Job, Contract, Outcome, ActualCost, JCFTKeyID,
           CASE WHEN Outcome = 'BILLED' THEN JBCo END AS BillCompany,
           CASE WHEN Outcome = 'BILLED' THEN JBBillMonth END AS BillMonth,
           CASE WHEN Outcome = 'BILLED' THEN JBBillNumber END AS BillNumber
    FROM #FTDNBYTrace
    WHERE Outcome IN ('BILLED','UNBILLED - TICKETABLE SOURCE')
)
SELECT '04B Proposed JCFT groups' AS ResultSet, JCCo AS OriginalJCCo, Job AS OriginalJob,
       Contract AS OriginalContract, Outcome, BillCompany, BillMonth, BillNumber,
       CASE WHEN @TargetMatches = 1 THEN @TargetJCCo END AS ProposedJCCo,
       CASE WHEN @TargetMatches = 1 THEN @TargetContract END AS ProposedContract,
       CASE WHEN @TargetMatches = 1 THEN @TargetJob END AS ProposedJobContext,
       COUNT_BIG(*) AS CostRows, SUM(ActualCost) AS ActualCost,
       COUNT_BIG(JCFTKeyID) AS AlreadyTicketedCostRows
FROM Candidate GROUP BY JCCo, Job, Contract, Outcome, BillCompany, BillMonth, BillNumber
ORDER BY OriginalJCCo, OriginalJob, Outcome, BillCompany, BillMonth, BillNumber;

/* 5. Optional legacy crosswalk coverage for the Overview's non-null PO scope.
      This reads the source catalog on DNBY. Same-number PM matching is a check,
      since the legacy and target PM numbers may differ.
*/

IF @ShowLegacyCrosswalk = 1
BEGIN
    IF OBJECT_ID(N'CV_Viewpoint_Source.dbo.bJCCM','U') IS NOT NULL
       AND OBJECT_ID(N'CV_Viewpoint_Source.dbo.bJCJM','U') IS NOT NULL
       AND COL_LENGTH(N'CV_Viewpoint_Source.dbo.bJCCM','udOwnerPO') IS NOT NULL
    BEGIN
        EXEC sys.sp_executesql N'
            SELECT ''05 Legacy crosswalk coverage'' AS ResultSet, cm.Customer,
                   COUNT_BIG(DISTINCT cm.Contract) AS LegacyContracts, COUNT_BIG(j.Job) AS LegacyJobs,
                   COUNT_BIG(DISTINCT x.OldContract) AS CrosswalkContracts,
                   COUNT_BIG(DISTINCT dest.KeyID) AS ExistingTargetContracts,
                   COUNT_BIG(CASE WHEN pm.JobMatches = 1 THEN 1 END) AS JobsWithOneSameNumberPM
            FROM CV_Viewpoint_Source.dbo.bJCCM AS cm
            LEFT JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo = cm.JCCo AND j.Contract = cm.Contract
            LEFT JOIN dbo.budCrossRefContracts AS x ON x.OldJCCo = cm.JCCo
                AND x.OldContract = cm.Contract COLLATE DATABASE_DEFAULT
            LEFT JOIN dbo.bJCCM AS dest ON dest.JCCo = x.NewJCCo AND dest.Contract = x.NewContract
            OUTER APPLY (
                SELECT COUNT_BIG(*) AS JobMatches FROM dbo.bJCJM AS targetJob
                WHERE targetJob.JCCo = x.NewJCCo AND targetJob.Contract = x.NewContract
                  AND targetJob.ProjectMgr = j.ProjectMgr
            ) AS pm
            WHERE cm.JCCo = 1 AND cm.Customer IN (1355,1356) AND cm.ContractStatus = ''1''
              AND cm.DefaultBillType = ''T'' AND cm.udOwnerPO IS NOT NULL
            GROUP BY cm.Customer ORDER BY cm.Customer;';
    END
    ELSE
        SELECT '05 Legacy crosswalk coverage' AS ResultSet,
               'Source contract/job tables or udOwnerPO are unavailable to this login.' AS Finding;
END;
