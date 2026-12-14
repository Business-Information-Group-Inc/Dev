SET NOCOUNT ON;
SELECT DISTINCT x.OldJCCo AS LegacyCompany, x.NewJCCo AS TicketCompany,
       x.NewContract AS TicketContract, j.ProjectMgr AS LegacyPM
INTO #FTMockPM
FROM dbo.budCrossRefJCContract AS x
JOIN CV_Viewpoint_Source.dbo.bJCCM AS s ON s.JCCo=x.OldJCCo
    AND s.Contract COLLATE DATABASE_DEFAULT=x.OldContract
JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo=s.JCCo AND j.Contract=s.Contract
WHERE x.FT='Y';

SELECT '01 PM cross-reference for flagged legacy jobs' AS ResultSet,
       TRY_CONVERT(int, [Old JCCo]) AS OldJCCo, TRY_CONVERT(int, [Old ProjectMgr]) AS OldProjectMgr,
       TRY_CONVERT(int, [New JCCo]) AS NewJCCo, TRY_CONVERT(int, [New ProjectMgr]) AS NewProjectMgr,
       LTRIM(RTRIM([PM Name])) AS PMName, COUNT_BIG(*) AS CrossRefRows
FROM dbo.budCrossRefJCPM AS p
WHERE EXISTS (
    SELECT 1 FROM #FTMockPM AS sourcePM WHERE sourcePM.LegacyCompany=TRY_CONVERT(int,p.[Old JCCo])
         AND sourcePM.LegacyPM=TRY_CONVERT(int,p.[Old ProjectMgr])
)
GROUP BY TRY_CONVERT(int, [Old JCCo]),TRY_CONVERT(int, [Old ProjectMgr]),TRY_CONVERT(int, [New JCCo]),
         TRY_CONVERT(int, [New ProjectMgr]),LTRIM(RTRIM([PM Name]))
ORDER BY OldJCCo, OldProjectMgr, NewJCCo, NewProjectMgr;

SELECT '02 Field Ticket contract and PM combinations' AS ResultSet, v.TicketCompany,
       COUNT_BIG(*) AS DestinationContractPMPairs,
       COUNT_BIG(DISTINCT v.LegacyPM) AS DistinctLegacyPMs,
       COUNT_BIG(CASE WHEN sameCo.MatchCount=1 THEN 1 END) AS PairsWithOnePMMapToDestination
FROM #FTMockPM AS v
CROSS APPLY (SELECT COUNT_BIG(DISTINCT TRY_CONVERT(int,p.[New ProjectMgr])) AS MatchCount
    FROM dbo.budCrossRefJCPM AS p WHERE TRY_CONVERT(int,p.[Old JCCo])=v.LegacyCompany
    AND TRY_CONVERT(int,p.[Old ProjectMgr])=v.LegacyPM AND TRY_CONVERT(int,p.[New JCCo])=v.TicketCompany) AS sameCo
GROUP BY v.TicketCompany;
SELECT '03 Project manager cross-reference view' AS ResultSet, OBJECT_DEFINITION(OBJECT_ID('dbo.udCrossRefJCPM')) AS ViewDefinition;