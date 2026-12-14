SET NOCOUNT ON;
SELECT DISTINCT x.OldJCCo, x.OldContract, x.NewJCCo, x.NewContract
INTO #Flagged FROM dbo.budCrossRefJCContract AS x WHERE x.FT='Y' AND x.NewJCCo=230;
SELECT DISTINCT p.NewContract, j.ProjectMgr AS LegacyPM
INTO #ExpectedPM
FROM #Flagged AS p
JOIN CV_Viewpoint_Source.dbo.bJCCM AS c ON c.JCCo=p.OldJCCo AND c.Contract COLLATE DATABASE_DEFAULT=p.OldContract
JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo=c.JCCo AND j.Contract=c.Contract;
;WITH Targets AS (
    SELECT DISTINCT NewJCCo, NewContract FROM #Flagged
), JobMap AS (
    SELECT DISTINCT TRY_CONVERT(int,m.NewJCCo) AS NewJCCo, LTRIM(RTRIM(m.NewContract)) AS NewContract,
           NULLIF(LTRIM(RTRIM(m.NewJob)),'') AS NewJob
    FROM dbo.budCrossRefJCJobCP AS m
    JOIN #Flagged AS f ON f.OldJCCo=TRY_CONVERT(int,m.OldJCCo)
      AND f.OldContract=LTRIM(RTRIM(m.OldContract))
      AND f.NewJCCo=TRY_CONVERT(int,m.NewJCCo) AND f.NewContract=LTRIM(RTRIM(m.NewContract))
)
SELECT '01 Company 230 contract readiness' AS ResultSet, t.NewContract,
       c.KeyID AS ContractKeyID, c.ContractStatus, c.DefaultBillType, c.JBTemplate,
       tpl.KeyID AS TemplateKeyID, pm.ExpectedPMSlots, expected.ExpectedMappedJobs, expected.MappedJobsPresent,
       actual.ContractJobs, phase.BillablePhaseLinks, pos.CustomerPOs, bills.JBBills,
       bills.ARInterfacedBills, ft.ExistingTickets
FROM Targets AS t
LEFT JOIN dbo.bJCCM AS c ON c.JCCo=t.NewJCCo AND c.Contract=t.NewContract
LEFT JOIN dbo.bJBTM AS tpl ON tpl.JBCo=c.JCCo AND tpl.Template=c.JBTemplate
OUTER APPLY (SELECT COUNT_BIG(*) AS ExpectedPMSlots FROM #ExpectedPM AS m WHERE m.NewContract=t.NewContract) AS pm
OUTER APPLY (
    SELECT COUNT_BIG(m.NewJob) AS ExpectedMappedJobs, COUNT_BIG(j.KeyID) AS MappedJobsPresent
    FROM JobMap AS m LEFT JOIN dbo.bJCJM AS j ON j.JCCo=m.NewJCCo AND j.Contract=m.NewContract AND j.Job=m.NewJob
    WHERE m.NewJCCo=t.NewJCCo AND m.NewContract=t.NewContract
) AS expected
OUTER APPLY (
    SELECT COUNT_BIG(*) AS ContractJobs
    FROM dbo.bJCJM AS j WHERE j.JCCo=t.NewJCCo AND j.Contract=t.NewContract
) AS actual
OUTER APPLY (
    SELECT COUNT_BIG(*) AS BillablePhaseLinks
    FROM dbo.bJCJP AS p JOIN dbo.bJCCI AS i ON i.JCCo=p.JCCo AND i.Contract=p.Contract AND i.Item=p.Item
    WHERE p.JCCo=t.NewJCCo AND p.Contract=t.NewContract AND i.BillType IN ('T','B')
) AS phase
OUTER APPLY (SELECT COUNT_BIG(*) AS CustomerPOs FROM dbo.vJCCMPO AS p
    WHERE p.JCCo=t.NewJCCo AND p.Contract=t.NewContract) AS pos
OUTER APPLY (SELECT COUNT_BIG(*) AS JBBills, COUNT_BIG(b.ARTrans) AS ARInterfacedBills FROM dbo.bJBIN AS b
    WHERE b.JBCo=t.NewJCCo AND b.Contract=t.NewContract) AS bills
OUTER APPLY (SELECT COUNT_BIG(*) AS ExistingTickets FROM dbo.vJCFT AS f
    WHERE f.JCCo=t.NewJCCo AND f.Contract=t.NewContract) AS ft
ORDER BY t.NewContract;
SELECT '02 Company 230 PM setup' AS ResultSet, j.Contract, j.Job, j.ProjectMgr,
       CASE WHEN m.ProjectMgr IS NULL THEN 0 ELSE 1 END AS PMExistsInCompany230
FROM dbo.bJCJM AS j LEFT JOIN dbo.bJCMP AS m ON m.JCCo=j.JCCo AND m.ProjectMgr=j.ProjectMgr
WHERE j.JCCo=230 AND EXISTS (SELECT 1 FROM #Flagged AS f WHERE f.NewContract=j.Contract)
ORDER BY j.Contract,j.Job;
SELECT '03 Expected company 230 PM IDs' AS ResultSet,
       COUNT_BIG(DISTINCT p.LegacyPM) AS LegacyPMs,
       COUNT_BIG(DISTINCT CASE WHEN m.ProjectMgr IS NOT NULL THEN p.LegacyPM END) AS SamePMIdExistsIn230
FROM #ExpectedPM AS p
LEFT JOIN dbo.budCrossRefJCPM AS x ON TRY_CONVERT(int,x.[Old JCCo])=1
  AND TRY_CONVERT(int,x.[Old ProjectMgr])=p.LegacyPM AND TRY_CONVERT(int,x.[New JCCo])=130
LEFT JOIN dbo.bJCMP AS m ON m.JCCo=230 AND m.ProjectMgr=TRY_CONVERT(int,x.[New ProjectMgr]);