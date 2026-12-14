/*
    JF Electric Field Ticket source and destination plan | DNBY Viewpoint

    Run first. This batch reads the FT=Y contract cross-reference and shows
    missing setup, customer POs, job mappings, and the billed/unbilled volume.
    Writes are limited to local temporary tables.

    Set @ReviewLegacyJob to a source job to list candidate LegacyCostKeyID
    values. Set @ExportAllCandidateKeys only when exporting the full manifest.
    Set @ReviewDestinationContract to list actual destination JCCD keys once
    the data pass has loaded the new contract and its jobs. Match the keys
    using the approved conversion mapping before running script 02.
*/
SET NOCOUNT ON;

DECLARE @ReviewLegacyJob varchar(10) = NULL;
DECLARE @ExportAllCandidateKeys bit = 0;
DECLARE @ReviewDestinationContract varchar(10) = NULL;
DECLARE @ReviewDestinationJCCo tinyint = 130;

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


/* Client review rows for the planning batch's flagged source population. */

SELECT 'Client contract scope' AS ResultSet, f.OldJCCo, f.OldCustomer AS LegacyCustomer,
       f.OldContract, f.NewJCCo AS ContractMapCompany, f.NewContract AS ContractMapContract,
       f.MapJBTemplate, f.SourceStatus, f.SourceBillType,
       CASE WHEN f.SourceContractKey IS NULL THEN 'Flagged contract missing from source snapshot'
            ELSE 'Flagged contract outside original open T&M scope' END AS Finding
FROM #FTReadyContract AS f
WHERE f.SourceContractKey IS NULL OR ISNULL(f.SourceStatus,'') <> '1' OR ISNULL(f.SourceBillType,'') <> 'T'
   OR f.SourceCustomer NOT IN (1355,1356)
UNION ALL
SELECT 'Client contract scope', c.JCCo, c.Customer, c.Contract COLLATE DATABASE_DEFAULT,
       x.NewJCCo, x.NewContract, x.JBTemplate, c.ContractStatus, c.DefaultBillType,
       CASE WHEN x.KeyID IS NULL THEN 'Original scope contract missing from contract cross-reference'
            ELSE 'Original scope contract is not flagged for Field Tickets' END
FROM CV_Viewpoint_Source.dbo.bJCCM AS c
LEFT JOIN dbo.budCrossRefJCContract AS x
    ON x.OldJCCo = c.JCCo AND x.OldContract = c.Contract COLLATE DATABASE_DEFAULT
WHERE c.JCCo = 1 AND c.Customer IN (1355,1356) AND c.ContractStatus = '1' AND c.DefaultBillType = 'T'
  AND c.udOwnerPO IS NOT NULL AND ISNULL(x.FT,'') <> 'Y'
ORDER BY Finding, LegacyCustomer, OldContract;

SELECT 'Client blank POs' AS ResultSet, s.OldJCCo, s.OldCustomer AS LegacyCustomer,
       s.OldContract, s.NewJCCo, s.NewContract
FROM #FTReadyContract AS s
WHERE s.SourceContractKey IS NOT NULL AND s.LegacyPO IS NULL
ORDER BY s.NewJCCo, s.NewContract, s.OldContract;

SELECT 'Client destination PM jobs' AS ResultSet, j.NewJCCo, j.NewContract, j.LegacyPM,
       pm.NewProjectMgr AS MappedProjectMgr, COUNT_BIG(j.OldJob) AS LegacyJobs,
       COUNT_BIG(DISTINCT targetJob.Job) AS CurrentJobsForMappedPM
FROM #FTReadyJob AS j
LEFT JOIN #FTPMMapping AS pm ON pm.OldJCCo = j.OldJCCo AND pm.OldProjectMgr = j.LegacyPM
    AND pm.NewJCCo = j.NewJCCo
LEFT JOIN (
    SELECT JCCo, Contract, ProjectMgr, MIN(Job) AS Job
    FROM dbo.bJCJM GROUP BY JCCo, Contract, ProjectMgr HAVING COUNT_BIG(*) = 1
) AS targetJob ON targetJob.JCCo = j.NewJCCo AND targetJob.Contract = j.NewContract
    AND targetJob.ProjectMgr = pm.NewProjectMgr
WHERE j.OldJob IS NOT NULL
GROUP BY j.NewJCCo, j.NewContract, j.LegacyPM, pm.NewProjectMgr
ORDER BY j.NewJCCo, j.NewContract, j.LegacyPM, pm.NewProjectMgr;

SELECT DISTINCT c.JCCo AS OldJCCo, c.Job COLLATE DATABASE_DEFAULT AS OldJob,
       c.Contract COLLATE DATABASE_DEFAULT AS OldContract, c.Phase COLLATE DATABASE_DEFAULT AS OldPhase,
       c.NewJCCo, c.NewContract
INTO #FTClientCostPhases
FROM #FTSourceCost AS c
LEFT JOIN #FTVerifiedSourceBill AS h ON h.CostKeyID = c.CostKeyID
WHERE h.BillEvidence = 'AR INTERFACED'
   OR (ISNULL(c.JBBillStatus,'0') = '0' AND c.JBBillMonth IS NULL AND ISNULL(c.JBBillNumber,0) = 0
       AND c.TicketableSource = 1 AND NOT EXISTS (
           SELECT 1 FROM CV_Viewpoint_Source.dbo.bJBIJ AS b
           WHERE b.JBCo = c.JCCo AND b.JCMonth = c.Mth AND b.JCTrans = c.CostTrans
       ));

SELECT 'Client job cross-references' AS ResultSet, j.OldJCCo, j.OldContract, j.OldJob, j.LegacyPM,
       j.NewJCCo AS ContractMapCompany, j.NewContract AS ContractMapContract, 
       m.NewJCCo AS PhaseMapCompany, m.NewContract AS PhaseMapContract, m.NewJob AS PhaseMapJob,
       ISNULL(ph.CostPhases,0) AS CostPhases,
       CASE WHEN m.OldJob IS NULL THEN 'Job or phase cross-reference missing'
            WHEN m.NewJCCo IS NULL OR m.NewContract IS NULL OR m.NewJob IS NULL THEN 'Job or phase destination incomplete'
            WHEN m.NewJCCo <> j.NewJCCo OR m.NewContract <> j.NewContract THEN 'Job or phase map points to a different destination'
            ELSE 'Mapped job missing from destination contract' END AS Finding
FROM #FTReadyJob AS j
LEFT JOIN #FTReadyJobMap AS m ON m.OldJCCo = j.OldJCCo AND m.OldJob = j.OldJob
LEFT JOIN (SELECT OldJCCo, OldJob, COUNT_BIG(*) AS CostPhases
           FROM #FTClientCostPhases GROUP BY OldJCCo, OldJob) AS ph ON ph.OldJCCo = j.OldJCCo AND ph.OldJob = j.OldJob
WHERE j.OldJob IS NOT NULL AND (
    m.OldJob IS NULL OR m.NewJCCo IS NULL OR m.NewContract IS NULL OR m.NewJob IS NULL
    OR m.NewJCCo <> j.NewJCCo OR m.NewContract <> j.NewContract
    OR NOT EXISTS (SELECT 1 FROM dbo.bJCJM AS dest
                   WHERE dest.JCCo = j.NewJCCo AND dest.Contract = j.NewContract AND dest.Job = m.NewJob)
)
ORDER BY Finding, j.NewJCCo, j.NewContract, j.OldContract, j.OldJob;

SELECT DISTINCT k.OldJCCo, k.OldContract, k.OldJob, k.OldPhase, k.NewJCCo AS ContractMapCompany,
       k.NewContract AS ContractMapContract, phase.NewJCCo AS PhaseMapCompany,
       phase.NewContract AS PhaseMapContract, phase.NewJob AS PhaseMapJob, phase.NewPhase AS PhaseMapPhase,
       CASE WHEN phase.OldJob IS NULL THEN 'Phase mapping missing'
            WHEN phase.NewJCCo IS NULL OR phase.NewContract IS NULL OR phase.NewJob IS NULL OR phase.NewPhase IS NULL
                THEN 'Phase destination incomplete'
            WHEN phase.NewJCCo <> k.NewJCCo OR phase.NewContract <> k.NewContract
                THEN 'Phase map points to a different destination'
            ELSE 'Mapped phase missing from destination job' END AS Finding
INTO #FTClientPhaseExceptions
FROM #FTClientCostPhases AS k
LEFT JOIN dbo.budCrossRefJCJobCP AS raw ON TRY_CONVERT(int,LTRIM(RTRIM(raw.OldJCCo))) = k.OldJCCo
    AND LTRIM(RTRIM(raw.OldJob)) = LTRIM(RTRIM(k.OldJob))
    AND LTRIM(RTRIM(raw.OldPhase)) = LTRIM(RTRIM(k.OldPhase))
OUTER APPLY (SELECT NULLIF(LTRIM(RTRIM(raw.OldJob)),'') AS OldJob,
        TRY_CONVERT(int,NULLIF(LTRIM(RTRIM(raw.NewJCCo)),'')) AS NewJCCo,
        NULLIF(LTRIM(RTRIM(raw.NewContract)),'') AS NewContract,
        NULLIF(LTRIM(RTRIM(raw.NewJob)),'') AS NewJob,
        NULLIF(LTRIM(RTRIM(raw.NewPhase)),'') AS NewPhase) AS phase
WHERE phase.OldJob IS NULL OR phase.NewJCCo IS NULL OR phase.NewContract IS NULL
   OR phase.NewJob IS NULL OR phase.NewPhase IS NULL
   OR phase.NewJCCo <> k.NewJCCo OR phase.NewContract <> k.NewContract
   OR NOT EXISTS (SELECT 1 FROM dbo.bJCJP AS dest
                  WHERE dest.JCCo = k.NewJCCo AND dest.Contract = k.NewContract AND dest.Job = phase.NewJob
                    AND dest.Phase = phase.NewPhase);

SELECT 'Client phase cross-references' AS ResultSet, *
FROM #FTClientPhaseExceptions
ORDER BY Finding, ContractMapCompany, ContractMapContract, OldJob, OldPhase, PhaseMapJob, PhaseMapPhase;

SELECT 'Client pending AR bills' AS ResultSet, h.JCCo AS LegacyBillCompany,
       h.JBBillMonth AS LegacyBillMonth, h.JBBillNumber AS LegacyBillNumber,
       c.NewJCCo AS ContractMapCompany, c.NewContract AS ContractMapContract,
       COUNT_BIG(DISTINCT h.Job) AS LegacyJobs, COUNT_BIG(*) AS CostRows
FROM #FTVerifiedSourceBill AS h
JOIN #FTSourceCost AS c ON c.CostKeyID = h.CostKeyID
WHERE h.BillEvidence = 'PENDING AR'
GROUP BY h.JCCo, h.JBBillMonth, h.JBBillNumber, c.NewJCCo, c.NewContract
ORDER BY h.JBBillMonth, h.JBBillNumber, c.NewJCCo, c.NewContract;


SELECT '22 PM cross-reference for company 130' AS ResultSet,
       TRY_CONVERT(int, p.[Old JCCo]) AS OldJCCo,
       TRY_CONVERT(int, p.[Old ProjectMgr]) AS OldPM,
       m.ProjectMgr AS PM130,
       LTRIM(RTRIM(p.[PM Name])) AS PMName,
       CASE WHEN EXISTS (
           SELECT 1 FROM #FTReadyJob AS j WHERE j.OldJCCo=TRY_CONVERT(int,p.[Old JCCo])
            AND j.LegacyPM=TRY_CONVERT(int,p.[Old ProjectMgr]) AND j.OldJob IS NOT NULL
       ) THEN 1 ELSE 0 END AS UsedByMockFTJobs,
       CASE WHEN EXISTS (SELECT 1 FROM dbo.bJCMP AS a WHERE a.JCCo=230 AND a.ProjectMgr=m.ProjectMgr)
            THEN 1 ELSE 0 END AS SameIDExistsIn230
FROM dbo.budCrossRefJCPM AS p
JOIN dbo.bJCMP AS m ON m.JCCo=TRY_CONVERT(int,p.[New JCCo])
 AND m.ProjectMgr=TRY_CONVERT(int,p.[New ProjectMgr])
WHERE m.JCCo=130
ORDER BY UsedByMockFTJobs DESC,m.ProjectMgr;

SELECT '23 PM map into company 230' AS ResultSet, COUNT_BIG(*) AS ScopedPMMapRows,
       COUNT_BIG(CASE WHEN m.ProjectMgr IS NOT NULL THEN 1 END) AS WithCompany230PMMaster
FROM dbo.budCrossRefJCPM AS p
LEFT JOIN dbo.bJCMP AS m ON m.JCCo=230 AND m.ProjectMgr=TRY_CONVERT(int,p.[New ProjectMgr])
WHERE TRY_CONVERT(int,p.[New JCCo])=230 AND EXISTS (
    SELECT 1 FROM #FTReadyJob AS j WHERE j.OldJCCo=TRY_CONVERT(int,p.[Old JCCo])
      AND j.LegacyPM=TRY_CONVERT(int,p.[Old ProjectMgr]) AND j.OldJob IS NOT NULL
);

SELECT '24 Job-phase rows selected by proposed contract query' AS ResultSet,
       TRY_CONVERT(int,p.NewJCCo) AS DestinationCompany, COUNT_BIG(*) AS PhaseRows,
       COUNT_BIG(DISTINCT LTRIM(RTRIM(p.NewContract))) AS ContractCodes
FROM dbo.budCrossRefJCJobCP AS p
WHERE EXISTS (SELECT 1 FROM #FTReadyContract AS x WHERE x.NewContract=LTRIM(RTRIM(p.NewContract)))
GROUP BY TRY_CONVERT(int,p.NewJCCo);

SELECT DISTINCT j.OldJCCo,j.OldContract,j.OldJob,j.NewJCCo,j.NewContract,
       m.NewJCCo AS PhaseMapCompany,m.NewContract AS PhaseMapContract,m.NewJob AS PhaseMapJob
INTO #FTCurrentCP
FROM #FTReadyJob AS j
LEFT JOIN (
   SELECT TRY_CONVERT(int,OldJCCo) AS OldJCCo,LTRIM(RTRIM(OldJob)) AS OldJob,
          LTRIM(RTRIM(OldContract)) AS OldContract,TRY_CONVERT(int,NewJCCo) AS NewJCCo,
          NULLIF(LTRIM(RTRIM(NewContract)),'') AS NewContract,NULLIF(LTRIM(RTRIM(NewJob)),'') AS NewJob
   FROM dbo.budCrossRefJCJobCP
) AS m ON m.OldJCCo=j.OldJCCo AND m.OldJob=LTRIM(RTRIM(j.OldJob))
 AND m.OldContract=LTRIM(RTRIM(j.OldContract))
WHERE j.OldJob IS NOT NULL;

;WITH PerJob AS (
    SELECT cp.OldJCCo,cp.OldContract,cp.OldJob,cp.NewJCCo,cp.NewContract,
           COUNT_BIG(CASE WHEN cp.PhaseMapCompany IS NOT NULL OR cp.PhaseMapJob IS NOT NULL THEN 1 END) AS AnyCandidate,
           COUNT_BIG(CASE WHEN cp.PhaseMapCompany=cp.NewJCCo AND cp.PhaseMapContract=cp.NewContract
                      AND cp.PhaseMapJob IS NOT NULL THEN 1 END) AS MatchingJobCandidates,
           COUNT_BIG(dst.KeyID) AS ExistingDestinationMatches
    FROM #FTCurrentCP AS cp
    LEFT JOIN dbo.bJCJM AS dst ON dst.JCCo=cp.NewJCCo AND dst.Contract=cp.NewContract
       AND dst.JCCo=cp.PhaseMapCompany AND dst.Contract=cp.PhaseMapContract AND dst.Job=cp.PhaseMapJob
    GROUP BY cp.OldJCCo,cp.OldContract,cp.OldJob,cp.NewJCCo,cp.NewContract
)
SELECT '25 Company and contract scoped mock job coverage' AS ResultSet, NewJCCo,
       COUNT_BIG(*) AS LegacyJobs,
       COUNT_BIG(CASE WHEN AnyCandidate=0 THEN 1 END) AS MissingCrossRef,
       COUNT_BIG(CASE WHEN AnyCandidate>0 AND MatchingJobCandidates=0 THEN 1 END) AS CrossRefDoesNotMatchFlaggedTarget,
       COUNT_BIG(CASE WHEN MatchingJobCandidates=1 THEN 1 END) AS OneTargetJobInCrossRef,
       COUNT_BIG(CASE WHEN MatchingJobCandidates>1 THEN 1 END) AS MultipleTargetJobsInCrossRef,
       COUNT_BIG(CASE WHEN MatchingJobCandidates=1 AND ExistingDestinationMatches=1 THEN 1 END) AS OneTargetJobFoundInJCJM
FROM PerJob GROUP BY NewJCCo;

SELECT '26 Cost-bearing phase exceptions' AS ResultSet, Finding, COUNT_BIG(*) AS PhaseRows
FROM #FTClientPhaseExceptions GROUP BY Finding ORDER BY Finding;