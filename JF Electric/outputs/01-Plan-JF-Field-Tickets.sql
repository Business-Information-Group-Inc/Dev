/*
    JF Electric Field Ticket source and destination plan | DNBY Viewpoint

    Run first. This batch reads the FT=Y contract cross-reference and shows
    missing setup, customer POs, job mappings, and the billed/unbilled volume.
    Writes are limited to local temporary tables.

    Set @ReviewLegacyJob to a source job to list candidate LegacyCostKeyID
    values. Set @ExportAllCandidateKeys only when exporting the full manifest.
    Set @ReviewDestinationContract to list actual destination JCCD keys once
    the data pass has loaded the new contract and its jobs. Match the keys
    using the approved conversion mapping, then preview the inputs with
    03-Load-Ready-JF-Field-Tickets-With-Journal.sql (@Apply = 0).
*/
SET NOCOUNT ON;

DECLARE @ReviewLegacyJob varchar(10) = NULL;
DECLARE @ExportAllCandidateKeys bit = 0;
DECLARE @ReviewDestinationContract varchar(10) = NULL;
DECLARE @ReviewDestinationJCCo tinyint = 230;

IF DB_NAME() <> N'Viewpoint'
    THROW 51000, 'Select the intended Viewpoint database.', 1;

DROP TABLE IF EXISTS #FTReadyContract, #FTReadyJob, #FTReadyJobMap, #FTSourcePM, #FTPMMapping,
                     #FTHistoricalPM, #FTSourceJob, #FTSourceCost, #FTVerifiedSourceBill;


SELECT x.KeyID AS CrosswalkKey, x.OldJCCo, x.OldContract, x.OldCustomer, x.NewJCCo, x.NewContract,
       NULLIF(LTRIM(RTRIM(x.JBTemplate)), '') AS MapJBTemplate, x.DefaultBillType AS MapBillType,
       NULLIF(LTRIM(RTRIM(x.CustRef)), '') AS MapCustRef,
       s.KeyID AS SourceContractKey, s.Customer AS SourceCustomer,
       s.ContractStatus AS SourceStatus, s.DefaultBillType AS SourceBillType,
       NULLIF(LTRIM(RTRIM(s.udOwnerPO)), '') COLLATE DATABASE_DEFAULT AS LegacyPO,
       CASE WHEN s.udOwnerPO IS NOT NULL THEN 1 ELSE 0 END AS SourcePONonNull
INTO #FTReadyContract
FROM dbo.budCrossRefJCContract AS x
LEFT JOIN CV_Viewpoint_Source.dbo.bJCCM AS s ON s.JCCo = x.OldJCCo
     AND s.Contract COLLATE DATABASE_DEFAULT = x.OldContract
WHERE x.FT = 'Y';

SELECT '01 Flagged contract scope' AS ResultSet, OldJCCo, OldCustomer, SourceCustomer,
       CASE WHEN SourceContractKey IS NULL THEN 'MISSING SOURCE CONTRACT'
            WHEN SourceStatus = '1' AND SourceBillType = 'T' AND SourcePONonNull = 1
                THEN 'OPEN TM WITH NON-NULL PO'
            ELSE 'OUTSIDE OVERVIEW SAMPLE FILTER' END AS SourceScope,
       COUNT_BIG(*) AS FlaggedRows, COUNT_BIG(DISTINCT OldContract) AS LegacyContracts,
       COUNT_BIG(DISTINCT NewContract) AS DestinationContracts,
       COUNT_BIG(CASE WHEN LegacyPO IS NULL THEN 1 END) AS BlankLegacyPO,
       COUNT_BIG(CASE WHEN MapCustRef IS NOT NULL THEN 1 END) AS PopulatedCustRef,
       COUNT_BIG(CASE WHEN LegacyPO = MapCustRef THEN 1 END) AS LegacyPOMatchesCustRef
FROM #FTReadyContract
GROUP BY OldJCCo, OldCustomer, SourceCustomer,
         CASE WHEN SourceContractKey IS NULL THEN 'MISSING SOURCE CONTRACT'
              WHEN SourceStatus = '1' AND SourceBillType = 'T' AND SourcePONonNull = 1
                  THEN 'OPEN TM WITH NON-NULL PO'
              ELSE 'OUTSIDE OVERVIEW SAMPLE FILTER' END
ORDER BY OldJCCo, OldCustomer, SourceCustomer, SourceScope;

SELECT '02 Contract mapping exceptions' AS ResultSet, OldJCCo, OldContract,
       COUNT_BIG(*) AS FlaggedRows, COUNT_BIG(DISTINCT NewContract) AS DestinationContracts
FROM #FTReadyContract GROUP BY OldJCCo, OldContract HAVING COUNT_BIG(*) > 1
ORDER BY OldJCCo, OldContract;

SELECT '03 Flagged outside original SQL filter' AS ResultSet, SourceCustomer, SourceStatus, SourceBillType,
       CASE WHEN LegacyPO IS NULL THEN 'NO USABLE PO' ELSE 'PO PRESENT' END AS LegacyPOState,
       COUNT_BIG(*) AS FlaggedContracts
FROM #FTReadyContract
WHERE SourceContractKey IS NOT NULL
  AND (SourceStatus <> '1' OR SourceBillType <> 'T' OR SourcePONonNull = 0
       OR SourceCustomer NOT IN (1355,1356))
GROUP BY SourceCustomer, SourceStatus, SourceBillType,
         CASE WHEN LegacyPO IS NULL THEN 'NO USABLE PO' ELSE 'PO PRESENT' END
ORDER BY SourceCustomer, SourceStatus, SourceBillType, LegacyPOState;

SELECT s.OldJCCo, s.OldContract, s.NewJCCo, s.NewContract,
       j.Job COLLATE DATABASE_DEFAULT AS OldJob, j.ProjectMgr AS LegacyPM
INTO #FTReadyJob
FROM #FTReadyContract AS s
LEFT JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo = s.OldJCCo
     AND j.Contract COLLATE DATABASE_DEFAULT = s.OldContract;

;WITH Contracts AS (
    SELECT NewJCCo, NewContract, COUNT_BIG(*) AS SourceContracts,
           COUNT_BIG(DISTINCT LegacyPO) AS DistinctLegacyPOs,
           COUNT_BIG(DISTINCT MapJBTemplate) AS MapTemplateCount,
           MIN(MapJBTemplate) AS FirstMapTemplate,
           COUNT_BIG(CASE WHEN LegacyPO IS NULL THEN 1 END) AS SourceContractsWithBlankPO
    FROM #FTReadyContract GROUP BY NewJCCo, NewContract
), Jobs AS (
    SELECT NewJCCo, NewContract, COUNT_BIG(OldJob) AS SourceJobs,
           COUNT_BIG(DISTINCT LegacyPM) AS LegacyPMs,
           COUNT_BIG(CASE WHEN OldJob IS NOT NULL AND LegacyPM IS NULL THEN 1 END) AS JobsWithNoLegacyPM
    FROM #FTReadyJob GROUP BY NewJCCo, NewContract
), MissingPO AS (
    SELECT s.NewJCCo, s.NewContract, COUNT_BIG(DISTINCT s.LegacyPO) AS MissingLegacyPOs,
           COUNT_BIG(*) AS SourceContractsWithUnmatchedPO
    FROM #FTReadyContract AS s
    WHERE s.LegacyPO IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM dbo.vJCCMPO AS p
                      WHERE p.JCCo = s.NewJCCo AND p.Contract = s.NewContract AND p.CustomerPO = s.LegacyPO)
    GROUP BY s.NewJCCo, s.NewContract
)
SELECT '04 Destination contract job ticket and PO readiness' AS ResultSet, s.NewJCCo, s.NewContract,
       s.SourceContracts, jobs.SourceJobs, jobs.LegacyPMs, jobs.JobsWithNoLegacyPM,
       d.KeyID AS DestinationContractKey, d.ContractStatus AS DestinationContractStatus,
       d.DefaultBillType AS DestinationBillType, d.JBTemplate AS DestinationJBTemplate,
       s.MapTemplateCount, s.FirstMapTemplate, s.DistinctLegacyPOs, s.SourceContractsWithBlankPO,
       ISNULL(m.MissingLegacyPOs,0) AS MissingLegacyPOs,
       ISNULL(m.SourceContractsWithUnmatchedPO,0) AS SourceContractsWithUnmatchedPO,
       targetJobs.TargetJobs, targetJobs.TargetPMs, targetPOs.TargetPOs, tickets.ExistingTickets
FROM Contracts AS s
LEFT JOIN Jobs AS jobs ON jobs.NewJCCo = s.NewJCCo AND jobs.NewContract = s.NewContract
LEFT JOIN MissingPO AS m ON m.NewJCCo = s.NewJCCo AND m.NewContract = s.NewContract
LEFT JOIN dbo.bJCCM AS d ON d.JCCo = s.NewJCCo AND d.Contract = s.NewContract
OUTER APPLY (
    SELECT COUNT_BIG(*) AS TargetJobs, COUNT_BIG(DISTINCT j.ProjectMgr) AS TargetPMs
    FROM dbo.bJCJM AS j WHERE j.JCCo = s.NewJCCo AND j.Contract = s.NewContract
) AS targetJobs
OUTER APPLY (
    SELECT COUNT_BIG(*) AS TargetPOs FROM dbo.vJCCMPO AS p
    WHERE p.JCCo = s.NewJCCo AND p.Contract = s.NewContract
) AS targetPOs
OUTER APPLY (
    SELECT COUNT_BIG(*) AS ExistingTickets FROM dbo.vJCFT AS t
    WHERE t.JCCo = s.NewJCCo AND t.Contract = s.NewContract
) AS tickets
ORDER BY s.NewJCCo, s.NewContract;

SELECT DISTINCT m.OldJCCo, m.OldJob, m.NewJCCo, m.NewContract, m.NewJob
INTO #FTReadyJobMap
FROM dbo.budCrossRefJCJobCP AS cp
CROSS APPLY (VALUES (
    TRY_CONVERT(int, NULLIF(LTRIM(RTRIM(cp.OldJCCo)), '')), NULLIF(LTRIM(RTRIM(cp.OldJob)), ''),
    TRY_CONVERT(int, NULLIF(LTRIM(RTRIM(cp.NewJCCo)), '')), NULLIF(LTRIM(RTRIM(cp.NewContract)), ''),
    NULLIF(LTRIM(RTRIM(cp.NewJob)), '')
)) AS m (OldJCCo, OldJob, NewJCCo, NewContract, NewJob)
WHERE EXISTS (
    SELECT 1 FROM #FTReadyJob AS s WHERE s.OldJCCo = m.OldJCCo AND s.OldJob = m.OldJob
);

;WITH Mapping AS (
    SELECT s.OldJCCo, s.OldJob, s.NewJCCo AS ContractCompany, s.NewContract,
           COUNT_BIG(cp.OldJob) AS JobMapTuples, COUNT_BIG(j.KeyID) AS ExactCompanyContractJobMatches,
           MIN(cp.NewJCCo) AS FirstMappedCompany, MAX(cp.NewJCCo) AS LastMappedCompany
    FROM #FTReadyJob AS s
    LEFT JOIN #FTReadyJobMap AS cp ON cp.OldJCCo = s.OldJCCo AND cp.OldJob = s.OldJob
    LEFT JOIN dbo.bJCJM AS j ON j.JCCo = s.NewJCCo AND j.Contract = s.NewContract
         AND j.JCCo = cp.NewJCCo AND j.Contract = cp.NewContract AND j.Job = cp.NewJob
    WHERE s.OldJob IS NOT NULL
    GROUP BY s.OldJCCo, s.OldJob, s.NewJCCo, s.NewContract
)
SELECT '05 Job cross-reference resolution' AS ResultSet, ContractCompany, FirstMappedCompany, LastMappedCompany,
       COUNT_BIG(*) AS LegacyJobs, COUNT_BIG(CASE WHEN JobMapTuples = 0 THEN 1 END) AS JobsWithoutMap,
       COUNT_BIG(CASE WHEN JobMapTuples = 1 THEN 1 END) AS JobsWithOneMap,
       COUNT_BIG(CASE WHEN JobMapTuples > 1 THEN 1 END) AS JobsWithMultipleMaps,
       COUNT_BIG(CASE WHEN ExactCompanyContractJobMatches = 1 THEN 1 END) AS ExactJobMatches
FROM Mapping
GROUP BY ContractCompany, FirstMappedCompany, LastMappedCompany
ORDER BY ContractCompany, FirstMappedCompany, LastMappedCompany;

SELECT '06 Legacy job availability' AS ResultSet,
       COUNT_BIG(OldJob) AS LegacyJobs, COUNT_BIG(DISTINCT OldContract) AS LegacyContracts,
       COUNT_BIG(CASE WHEN OldJob IS NULL THEN 1 END) AS ContractsWithoutSourceJobs
FROM #FTReadyJob;



SELECT DISTINCT x.OldJCCo, x.OldContract, x.NewJCCo, x.NewContract,
       j.ProjectMgr AS OldProjectMgr
INTO #FTSourcePM
FROM dbo.budCrossRefJCContract AS x
JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo = x.OldJCCo
    AND j.Contract COLLATE DATABASE_DEFAULT = x.OldContract
WHERE x.FT = 'Y';

SELECT DISTINCT TRY_CONVERT(int, [Old JCCo]) AS OldJCCo,
       TRY_CONVERT(int, [Old ProjectMgr]) AS OldProjectMgr,
       TRY_CONVERT(int, [New JCCo]) AS NewJCCo,
       TRY_CONVERT(int, [New ProjectMgr]) AS NewProjectMgr
INTO #FTPMMapping
FROM dbo.budCrossRefJCPM;

SELECT '02 PM cross-reference company and IDs' AS ResultSet, pm.OldJCCo, pm.NewJCCo,
       COUNT_BIG(*) AS MappedPMs,
       COUNT_BIG(CASE WHEN pm.NewProjectMgr IS NULL THEN 1 END) AS BlankNewPMs
FROM #FTPMMapping AS pm
WHERE EXISTS (SELECT 1 FROM #FTSourcePM AS src WHERE src.OldJCCo = pm.OldJCCo
              AND src.OldProjectMgr = pm.OldProjectMgr)
GROUP BY pm.OldJCCo, pm.NewJCCo ORDER BY pm.OldJCCo, pm.NewJCCo;

SELECT DISTINCT s.OldJCCo, s.NewJCCo, s.NewContract, s.OldProjectMgr
INTO #FTHistoricalPM
FROM #FTSourcePM AS s;

SELECT '03 Destination job slots by legacy PM' AS ResultSet, s.NewJCCo, s.NewContract,
       s.OldProjectMgr, COUNT_BIG(m.NewProjectMgr) AS SameCompanyPMMappings,
       MIN(m.NewProjectMgr) AS FirstMappedPM
FROM #FTHistoricalPM AS s
LEFT JOIN #FTPMMapping AS m ON m.OldJCCo = s.OldJCCo AND m.OldProjectMgr = s.OldProjectMgr
    AND m.NewJCCo = s.NewJCCo
GROUP BY s.NewJCCo, s.NewContract, s.OldProjectMgr ORDER BY s.NewJCCo, s.NewContract, s.OldProjectMgr;

SELECT '04 Imported contract templates' AS ResultSet, x.NewJCCo, x.NewContract,
       NULLIF(LTRIM(RTRIM(x.JBTemplate)), '') AS CrosswalkJBTemplate,
       COUNT_BIG(DISTINCT x.OldContract) AS OldContracts,
       COUNT_BIG(DISTINCT jbt.KeyID) AS MatchesInTargetCompany,
       COUNT_BIG(DISTINCT phase2.KeyID) AS SameNameMatchesInCompany230
FROM dbo.budCrossRefJCContract AS x
LEFT JOIN dbo.bJBTM AS jbt ON jbt.JBCo = x.NewJCCo AND jbt.Template = NULLIF(LTRIM(RTRIM(x.JBTemplate)), '')
LEFT JOIN dbo.bJBTM AS phase2 ON phase2.JBCo = 230 AND phase2.Template = NULLIF(LTRIM(RTRIM(x.JBTemplate)), '')
WHERE x.FT = 'Y'
GROUP BY x.NewJCCo, x.NewContract, NULLIF(LTRIM(RTRIM(x.JBTemplate)), '')
ORDER BY x.NewJCCo, x.NewContract, CrosswalkJBTemplate;



SELECT x.OldJCCo, j.Job, j.Contract, x.NewJCCo, x.NewContract, cm.DefaultBillType,
       tm.Template AS LegacyTemplate, tm.IncludePOReceipts
INTO #FTSourceJob
FROM dbo.budCrossRefJCContract AS x
JOIN CV_Viewpoint_Source.dbo.bJCCM AS cm ON cm.JCCo = x.OldJCCo
    AND cm.Contract COLLATE DATABASE_DEFAULT = x.OldContract
JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo = cm.JCCo AND j.Contract = cm.Contract
LEFT JOIN CV_Viewpoint_Source.dbo.bJBTM AS tm ON tm.JBCo = cm.JCCo AND tm.Template = cm.JBTemplate
WHERE x.FT = 'Y';

SELECT c.KeyID AS CostKeyID, c.JCCo, c.Job, c.Phase, c.CostType, s.Contract, s.NewJCCo, s.NewContract, c.Mth, c.CostTrans, c.ActualCost,
       c.JBBillStatus, c.JBBillMonth, c.JBBillNumber, c.JCFTKeyID,
       CASE WHEN s.LegacyTemplate IS NOT NULL AND s.DefaultBillType IN ('T','B')
                 AND c.Source IN ('AP Entry','JC CostAdj','EMRev','PR Entry','JC MatUse','MS Tickets',
                                  'IN MatlOrd','AR Receipt','SM WorkOrd',
                                  CASE s.IncludePOReceipts WHEN 'Y' THEN 'PO Receipt' END)
            THEN 1 ELSE 0 END AS TicketableSource
INTO #FTSourceCost
FROM #FTSourceJob AS s
JOIN CV_Viewpoint_Source.dbo.bJCCD AS c ON c.JCCo = s.OldJCCo AND c.Job = s.Job;

SELECT '01 Flagged cost population by native state' AS ResultSet,
       c.JBBillStatus, c.TicketableSource,
       COUNT_BIG(*) AS SourceCostRows, COUNT_BIG(DISTINCT c.Job) AS SourceJobs,
       COUNT_BIG(c.JCFTKeyID) AS ExistingTicketReferences,
       COUNT_BIG(CASE WHEN c.JBBillMonth IS NOT NULL OR ISNULL(c.JBBillNumber,0) <> 0 THEN 1 END) AS RowsWithBillReference
FROM #FTSourceCost AS c
GROUP BY c.JBBillStatus, c.TicketableSource
ORDER BY c.JBBillStatus, c.TicketableSource;



SELECT c.CostKeyID, c.JCCo, c.Job, c.JBBillMonth, c.JBBillNumber,
       CASE WHEN h.KeyID IS NULL OR verified.BridgeRows <> 1 OR verified.LineMatches <> 1 THEN 'BILL LINK NEEDS REVIEW'
            WHEN h.ARTrans IS NULL THEN 'PENDING AR'
            ELSE 'AR INTERFACED' END AS BillEvidence
INTO #FTVerifiedSourceBill
FROM #FTSourceCost AS c
LEFT JOIN CV_Viewpoint_Source.dbo.bJBIN AS h ON h.JBCo = c.JCCo AND h.BillMonth = c.JBBillMonth
    AND h.BillNumber = c.JBBillNumber AND h.Contract = c.Contract AND h.BillType IN ('T','B')
OUTER APPLY (
    SELECT COUNT_BIG(*) AS BridgeRows, COUNT_BIG(d.KeyID) AS LineMatches
    FROM CV_Viewpoint_Source.dbo.bJBIJ AS b
    LEFT JOIN CV_Viewpoint_Source.dbo.bJBID AS d ON d.JBCo = b.JBCo AND d.BillMonth = b.BillMonth
        AND d.BillNumber = b.BillNumber AND d.Line = b.Line AND d.Seq = b.Seq AND b.BillStatus = 1
        AND b.BillMonth = h.BillMonth AND b.BillNumber = h.BillNumber
    WHERE b.JBCo = c.JCCo AND b.JCMonth = c.Mth AND b.JCTrans = c.CostTrans
) AS verified
WHERE c.JBBillStatus = '1';


;WITH JobBill AS (
    SELECT JCCo, Job, JBBillMonth, JBBillNumber, BillEvidence, COUNT_BIG(*) AS CostRows
    FROM #FTVerifiedSourceBill
    GROUP BY JCCo, Job, JBBillMonth, JBBillNumber, BillEvidence
)
SELECT 'Historical source bill groups' AS ResultSet, BillEvidence, COUNT_BIG(*) AS JobBillGroups,
       SUM(CostRows) AS SourceCostRows
FROM JobBill GROUP BY BillEvidence ORDER BY BillEvidence;

SELECT '03 Unbilled candidate size before target reconciliation' AS ResultSet,
       COUNT_BIG(*) AS EligibleSourceRows, COUNT_BIG(DISTINCT c.Job) AS CandidateJobGroups,
       COUNT_BIG(c.JCFTKeyID) AS ExistingSourceTicketLinks
FROM #FTSourceCost AS c
WHERE ISNULL(c.JBBillStatus,'0') = '0' AND c.JBBillMonth IS NULL AND ISNULL(c.JBBillNumber,0) = 0
  AND c.TicketableSource = 1
  AND NOT EXISTS (
      SELECT 1 FROM CV_Viewpoint_Source.dbo.bJBIJ AS b
      WHERE b.JBCo = c.JCCo AND b.JCMonth = c.Mth AND b.JCTrans = c.CostTrans
  );

SELECT '04 Target billing rows for the mapped contracts' AS ResultSet,
       COUNT_BIG(*) AS TargetBills, COUNT_BIG(h.ARTrans) AS TargetARInterfacedBills
FROM dbo.bJBIN AS h
WHERE EXISTS (SELECT 1 FROM dbo.budCrossRefJCContract AS x WHERE x.FT = 'Y'
              AND x.NewJCCo = h.JBCo AND x.NewContract = h.Contract);

SELECT '05 Legacy customer mapping candidates' AS ResultSet,
       map.[Customer Group], map.[Old Customer Number], map.[New Customer Number]
FROM dbo.budCrossRefARCustomers AS map
WHERE TRY_CONVERT(int,map.[Old Customer Number]) IN (1355,1356)
ORDER BY map.[Old Customer Number], map.[Customer Group], map.[New Customer Number];



SELECT 'Candidate PO setup' AS ResultSet, s.NewJCCo, s.NewContract, s.LegacyPO AS CustomerPO,
       COUNT_BIG(*) AS LegacyContracts,
       CASE WHEN p.KeyID IS NULL THEN 'MISSING' WHEN p.InactiveYN = 'Y' THEN 'INACTIVE' ELSE 'PRESENT' END AS POState,
       p.LimitAmt, p.SeparateInvoiceYN
FROM #FTReadyContract AS s
LEFT JOIN dbo.vJCCMPO AS p ON p.JCCo = s.NewJCCo AND p.Contract = s.NewContract AND p.CustomerPO = s.LegacyPO
WHERE s.LegacyPO IS NOT NULL
GROUP BY s.NewJCCo, s.NewContract, s.LegacyPO, p.KeyID, p.InactiveYN, p.LimitAmt, p.SeparateInvoiceYN
ORDER BY s.NewJCCo, s.NewContract, s.LegacyPO;

IF @ReviewLegacyJob IS NOT NULL OR @ExportAllCandidateKeys = 1
BEGIN
    SELECT 'Manifest candidate source costs' AS ResultSet,
           c.CostKeyID AS LegacyCostKeyID, c.JCCo AS LegacyJCCo, c.Job AS LegacyJob,
           c.Contract AS LegacyContract, c.Mth AS LegacyCostMonth, c.CostTrans AS LegacyCostTrans,
           c.Phase AS LegacyPhase, c.CostType AS LegacyCostType, c.ActualCost,
           s.LegacyPO, c.NewJCCo AS RequiredJCCo, c.NewContract AS RequiredContract,
           c.JBBillMonth AS LegacyBillMonth, c.JBBillNumber AS LegacyBillNumber,
           IFI.BillEvidence AS LegacyBillEvidence,
           CASE WHEN IFI.BillEvidence = 'AR INTERFACED' THEN 'B'
                WHEN ISNULL(c.JBBillStatus,'0') = '0' AND c.JBBillMonth IS NULL
                     AND ISNULL(c.JBBillNumber,0) = 0 AND c.TicketableSource = 1
                     AND NOT EXISTS (
                        SELECT 1 FROM CV_Viewpoint_Source.dbo.bJBIJ AS b
                        WHERE b.JBCo = c.JCCo AND b.JCMonth = c.Mth AND b.JCTrans = c.CostTrans
                     ) THEN 'U' END AS CandidateBucket,
           CONVERT(bigint,NULL) AS TargetCostKeyID
    FROM #FTSourceCost AS c
    LEFT JOIN #FTVerifiedSourceBill AS IFI ON IFI.CostKeyID = c.CostKeyID
    JOIN #FTReadyContract AS s ON s.OldJCCo = c.JCCo
        AND s.OldContract = c.Contract COLLATE DATABASE_DEFAULT
    WHERE (@ReviewLegacyJob IS NULL OR c.Job = @ReviewLegacyJob)
    ORDER BY c.Job, c.Mth, c.CostTrans;
END;

IF @ReviewDestinationContract IS NOT NULL
BEGIN
    SELECT 'Destination cost keys for approved matching' AS ResultSet, c.KeyID AS TargetCostKeyID,
           c.JCCo, j.Contract, c.Job, c.Phase, c.CostType, c.Mth, c.CostTrans, c.ActualCost, c.ActualHours,
           c.ActualUnits, c.JBBillStatus, c.JBBillMonth, c.JBBillNumber, c.JCFTKeyID
    FROM dbo.bJCCD AS c
    JOIN dbo.bJCJM AS j ON j.JCCo = c.JCCo AND j.Job = c.Job
    WHERE j.JCCo = @ReviewDestinationJCCo AND j.Contract = @ReviewDestinationContract
    ORDER BY c.Job, c.Mth, c.CostTrans;
END;
