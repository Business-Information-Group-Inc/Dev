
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
