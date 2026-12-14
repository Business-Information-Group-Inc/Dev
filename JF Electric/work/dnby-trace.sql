SET NOCOUNT ON;

SELECT '01 Billing field and index metadata' AS ResultSet, o.name AS ObjectName, c.name AS ColumnName,
       TYPE_NAME(c.user_type_id) AS DeclaredType, c.is_nullable,
       i.name AS IndexName, i.is_unique, ic.key_ordinal
FROM sys.objects AS o
JOIN sys.columns AS c ON c.object_id = o.object_id
LEFT JOIN sys.index_columns AS ic
    ON ic.object_id = c.object_id AND ic.column_id = c.column_id AND ic.key_ordinal > 0
LEFT JOIN sys.indexes AS i ON i.object_id = ic.object_id AND i.index_id = ic.index_id
WHERE o.schema_id = SCHEMA_ID('dbo')
  AND o.name IN ('bJCCD','bJBIN','bJBIL','bJBIJ','bJBID','vJCFT','vJCCMPO','bJCCM','bJCJM')
  AND (c.name IN ('JCCo','JBCo','Contract','Job','KeyID','JCFTKeyID','JBBillStatus',
                  'ARTrans','Invoice','BillType','RecType','BillMonth','BillNumber','Line','Seq',
                  'JBTemplate','udOwnerPO','ProjectMgr','CustomerPO') OR c.name LIKE '%Status%')
ORDER BY o.name, i.name, ic.key_ordinal, c.name;

SELECT '02 Status transition definitions' AS ResultSet, o.name AS ObjectName,
       CASE WHEN o.name IN ('btJBIJi','btJBIJu','btJBINi','btJBINu') THEN m.definition
            WHEN CHARINDEX('JBBillStatus', m.definition) > 0
            THEN SUBSTRING(m.definition, CASE WHEN CHARINDEX('JBBillStatus', m.definition) <= 450
                                  THEN 1 ELSE CHARINDEX('JBBillStatus', m.definition) - 450 END, 1150)
       END AS Definition
FROM sys.sql_modules AS m
JOIN sys.objects AS o ON o.object_id = m.object_id
WHERE o.schema_id = SCHEMA_ID('dbo') AND
      (o.name IN ('btJBIJi','btJBIJu','btJBINi','btJBINu')
       OR (o.name LIKE '%JB%' AND (m.definition LIKE '%JBBillStatus%=%2%'
                              OR m.definition LIKE '%JBBillStatus%=%1%')))
ORDER BY o.name;

SELECT '03 Legacy scope by customer and template' AS ResultSet, cm.Customer, cm.JBTemplate,
       COUNT_BIG(DISTINCT cm.Contract) AS ActiveTMContracts, COUNT_BIG(j.Job) AS Jobs,
       COUNT_BIG(DISTINCT CASE WHEN x.KeyID IS NOT NULL THEN cm.Contract END) AS CrosswalkContracts,
       COUNT_BIG(DISTINCT x.NewContract) AS DistinctTargetContractCodes
FROM dbo.bJCCM AS cm
LEFT JOIN dbo.bJCJM AS j ON j.JCCo = cm.JCCo AND j.Contract = cm.Contract
LEFT JOIN dbo.budCrossRefContracts AS x ON x.OldJCCo = cm.JCCo AND x.OldContract = cm.Contract
WHERE cm.JCCo = 1 AND cm.Customer IN (1355,1356) AND cm.ContractStatus = 1 AND cm.DefaultBillType = 'T'
GROUP BY cm.Customer, cm.JBTemplate ORDER BY cm.Customer, cm.JBTemplate;

SELECT TOP (6) '04A Legacy example' AS ResultSet, cm.Customer, cm.JCCo, cm.Contract, cm.JBTemplate, j.Job,
       j.ProjectMgr, b.BillMonth, b.BillNumber, b.ARTrans, x.NewJCCo, x.NewContract
INTO #FTLegacyExamples
FROM dbo.bJCCM AS cm
JOIN dbo.bJCJM AS j ON j.JCCo = cm.JCCo AND j.Contract = cm.Contract
JOIN dbo.bJBIN AS b ON b.JBCo = cm.JCCo AND b.Contract = cm.Contract
CROSS APPLY (SELECT TOP (1) c.KeyID FROM dbo.bJCCD AS c
             WHERE c.JCCo = j.JCCo AND c.Job = j.Job
               AND c.JBBillMonth = b.BillMonth AND c.JBBillNumber = b.BillNumber AND c.JBBillStatus = 2
             ORDER BY c.KeyID) AS candidate
LEFT JOIN dbo.budCrossRefContracts AS x ON x.OldJCCo = cm.JCCo AND x.OldContract = cm.Contract
WHERE cm.JCCo = 1 AND cm.Customer IN (1355,1356) AND cm.ContractStatus = 1 AND cm.DefaultBillType = 'T'
  AND b.ARTrans IS NOT NULL
ORDER BY cm.Customer, cm.Contract, j.Job, b.BillMonth, b.BillNumber;

SELECT * FROM #FTLegacyExamples;

SELECT j.JCCo, j.Job, j.Contract, cm.JBTemplate, t.IncludePOReceipts
INTO #FTTraceJobs
FROM dbo.bJCJM AS j
JOIN dbo.bJCCM AS cm ON cm.JCCo = j.JCCo AND cm.Contract = j.Contract
LEFT JOIN dbo.bJBTM AS t ON t.JBCo = cm.JCCo AND t.Template = cm.JBTemplate
WHERE (j.JCCo = 130 AND j.Job IN ('2000000.01','2000000.02'))
   OR EXISTS (SELECT 1 FROM #FTLegacyExamples AS e WHERE e.JCCo = j.JCCo AND e.Job = j.Job);

SELECT '04B Trace jobs' AS ResultSet, * FROM #FTTraceJobs ORDER BY JCCo, Job;

SELECT c.KeyID, c.JCCo, c.Job, j.Contract, c.Mth, c.CostTrans, c.Phase, c.CostType, c.Source,
       c.JBBillStatus, c.JBBillMonth, c.JBBillNumber, c.JCFTKeyID, c.ReversalStatus, c.ActualCost,
       j.JBTemplate, j.IncludePOReceipts,
       CASE WHEN c.Source IN ('AP Entry','JC CostAdj','EMRev','PR Entry','JC MatUse','MS Tickets',
                              'IN MatlOrd','AR Receipt','SM WorkOrd',
                              CASE j.IncludePOReceipts WHEN 'Y' THEN 'PO Receipt' END)
            THEN 1 ELSE 0 END AS TicketableSource
INTO #FTTraceCosts
FROM #FTTraceJobs AS j
JOIN dbo.bJCCD AS c ON c.JCCo = j.JCCo AND c.Job = j.Job;

SELECT c.KeyID, COUNT_BIG(*) AS BridgeRows,
       SUM(CASE WHEN d.BillMonth = c.JBBillMonth AND d.BillNumber = c.JBBillNumber THEN 1 ELSE 0 END) AS CurrentBillRows,
       SUM(CASE WHEN d.BillMonth = c.JBBillMonth AND d.BillNumber = c.JBBillNumber
                 AND d.BillStatus = c.JBBillStatus THEN 1 ELSE 0 END) AS CurrentBillStateMatches,
       SUM(CASE WHEN d.BillMonth = c.JBBillMonth AND d.BillNumber = c.JBBillNumber
                 AND detail.KeyID IS NOT NULL THEN 1 ELSE 0 END) AS CurrentBillDetailMatches
INTO #FTBridgeStats
FROM #FTTraceCosts AS c
JOIN dbo.bJBIJ AS d ON d.JBCo = c.JCCo AND d.JCMonth = c.Mth AND d.JCTrans = c.CostTrans
LEFT JOIN dbo.bJBID AS detail ON detail.JBCo = d.JBCo AND detail.BillMonth = d.BillMonth
         AND detail.BillNumber = d.BillNumber AND detail.Line = d.Line AND detail.Seq = d.Seq
GROUP BY c.KeyID;

SELECT c.*, h.KeyID AS HeaderKeyID, h.Contract AS BillContract, h.ARTrans, h.BillType,
       COALESCE(s.BridgeRows,0) AS BridgeRows, COALESCE(s.CurrentBillRows,0) AS CurrentBillRows,
       COALESCE(s.CurrentBillStateMatches,0) AS CurrentBillStateMatches,
       COALESCE(s.CurrentBillDetailMatches,0) AS CurrentBillDetailMatches,
       f.FieldTicket, f.JCCo AS TicketCompany, f.Contract AS TicketContract, f.TicketJob,
       f.Status AS TicketStatus, f.JBBillMonth AS TicketBillMonth, f.JBBillNumber AS TicketBillNumber,
       CASE
           WHEN c.JBBillStatus = 2 AND h.ARTrans IS NOT NULL AND h.Contract = c.Contract
                AND s.CurrentBillStateMatches > 0 AND s.CurrentBillDetailMatches > 0 THEN 'BILLED VERIFIED'
           WHEN c.JBBillStatus = 2 THEN 'BILLED FLAG - REVIEW LINKS'
           WHEN c.JBBillStatus = 1 AND h.KeyID IS NOT NULL AND h.ARTrans IS NULL AND h.Contract = c.Contract
                AND s.CurrentBillStateMatches > 0 AND s.CurrentBillDetailMatches > 0 THEN 'ON BILL - AR PENDING'
           WHEN c.JBBillStatus = 1 THEN 'ON BILL FLAG - REVIEW LINKS'
           WHEN ISNULL(c.JBBillStatus,0) = 0 AND ISNULL(c.JBBillNumber,0) = 0
                AND c.JBBillMonth IS NULL AND s.KeyID IS NULL AND c.TicketableSource = 1
                AND c.IncludePOReceipts IS NOT NULL THEN 'UNBILLED - TICKETABLE SOURCE'
           WHEN ISNULL(c.JBBillStatus,0) = 0 AND ISNULL(c.JBBillNumber,0) = 0
                AND c.JBBillMonth IS NULL AND s.KeyID IS NULL AND c.TicketableSource = 0
                AND c.IncludePOReceipts IS NOT NULL THEN 'UNBILLED FLAG - OUTSIDE TICKET SOURCES'
           ELSE 'REVIEW'
       END AS Outcome
INTO #FTTraceOutcomes
FROM #FTTraceCosts AS c
LEFT JOIN #FTBridgeStats AS s ON s.KeyID = c.KeyID
LEFT JOIN dbo.bJBIN AS h ON h.JBCo = c.JCCo AND h.BillMonth = c.JBBillMonth AND h.BillNumber = c.JBBillNumber
LEFT JOIN dbo.vJCFT AS f ON f.KeyID = c.JCFTKeyID;

SELECT '05 Trace reconciliation' AS ResultSet, JCCo, Job, Outcome, COUNT_BIG(*) AS CostRows,
       SUM(ActualCost) AS ActualCost, COUNT_BIG(JCFTKeyID) AS TicketReferences,
       COUNT_BIG(FieldTicket) AS ResolvedTickets, COUNT_BIG(DISTINCT FieldTicket) AS DistinctTickets,
       SUM(CASE WHEN FieldTicket IS NOT NULL AND (TicketCompany <> JCCo OR TicketContract <> Contract)
                THEN 1 ELSE 0 END) AS TicketCompanyContractMismatches,
       SUM(CASE WHEN FieldTicket IS NOT NULL AND JBBillStatus IN (1,2)
                 AND (ISNULL(TicketBillNumber,-1) <> JBBillNumber OR ISNULL(TicketBillMonth,'19000101') <> JBBillMonth)
                THEN 1 ELSE 0 END) AS TicketBillMismatches,
       SUM(CASE WHEN CurrentBillRows > 1 OR BridgeRows > CurrentBillRows AND JBBillStatus IN (1,2)
                THEN 1 ELSE 0 END) AS CostsWithExtraBridgeRows
FROM #FTTraceOutcomes
GROUP BY JCCo, Job, Outcome ORDER BY JCCo, Job, Outcome;

SELECT '06 Bill-linked group evidence' AS ResultSet, JCCo, Job, JBBillStatus,
       JBBillMonth, JBBillNumber, ARTrans, BillType, Outcome,
       COUNT_BIG(*) AS CostRows, SUM(BridgeRows) AS BridgeRows,
       SUM(CurrentBillDetailMatches) AS DetailLinks, COUNT_BIG(DISTINCT FieldTicket) AS Tickets,
       MIN(FieldTicket) AS FirstFieldTicket, MAX(FieldTicket) AS LastFieldTicket
FROM #FTTraceOutcomes WHERE JBBillStatus IN (1,2)
GROUP BY JCCo, Job, JBBillStatus, JBBillMonth, JBBillNumber, ARTrans, BillType, Outcome
ORDER BY JCCo, Job, JBBillStatus, JBBillMonth, JBBillNumber;

SELECT '07 Unbilled ticket state and source' AS ResultSet, JCCo, Job, Outcome, Source, TicketStatus,
       COUNT_BIG(*) AS CostRows, COUNT_BIG(FieldTicket) AS AlreadyTicketed, SUM(ActualCost) AS ActualCost
FROM #FTTraceOutcomes WHERE ISNULL(JBBillStatus,0) = 0
GROUP BY JCCo, Job, Outcome, Source, TicketStatus ORDER BY JCCo, Job, Outcome, Source, TicketStatus;

SELECT '08 Proposed group summary' AS ResultSet, JCCo, Job, Contract,
       SUM(CASE WHEN Outcome = 'BILLED VERIFIED' THEN CostRows ELSE 0 END) AS BilledRows,
       SUM(CASE WHEN Outcome = 'BILLED VERIFIED' THEN 1 ELSE 0 END) AS BilledTicketGroups,
       SUM(CASE WHEN Outcome = 'UNBILLED - TICKETABLE SOURCE' THEN CostRows ELSE 0 END) AS UnbilledRows,
       SUM(CASE WHEN Outcome = 'UNBILLED - TICKETABLE SOURCE' THEN 1 ELSE 0 END) AS UnbilledTicketGroups
FROM (
    SELECT JCCo, Job, Contract, Outcome, JBBillMonth, NULLIF(JBBillNumber,0) AS BillNumber, COUNT_BIG(*) AS CostRows
    FROM #FTTraceOutcomes
    WHERE Outcome IN ('BILLED VERIFIED','UNBILLED - TICKETABLE SOURCE')
    GROUP BY JCCo, Job, Contract, Outcome, JBBillMonth, NULLIF(JBBillNumber,0)
) AS candidate
GROUP BY JCCo, Job, Contract ORDER BY JCCo, Job;

SELECT '09 Broken or cross-contract existing tickets' AS ResultSet, JCCo, Job, Contract, JCFTKeyID,
       TicketCompany, TicketContract, COUNT_BIG(*) AS CostRows
FROM #FTTraceOutcomes
WHERE JCFTKeyID IS NOT NULL AND (FieldTicket IS NULL OR TicketCompany <> JCCo OR TicketContract <> Contract)
GROUP BY JCCo, Job, Contract, JCFTKeyID, TicketCompany, TicketContract ORDER BY JCCo, Job, JCFTKeyID;
