SET NOCOUNT ON;

SELECT x.OldJCCo, j.Job, j.Contract, x.NewJCCo, x.NewContract, cm.DefaultBillType,
       tm.Template AS LegacyTemplate, tm.IncludePOReceipts
INTO #FTSourceJob
FROM dbo.budCrossRefJCContract AS x
JOIN CV_Viewpoint_Source.dbo.bJCCM AS cm ON cm.JCCo = x.OldJCCo
    AND cm.Contract COLLATE DATABASE_DEFAULT = x.OldContract
JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo = cm.JCCo AND j.Contract = cm.Contract
LEFT JOIN CV_Viewpoint_Source.dbo.bJBTM AS tm ON tm.JBCo = cm.JCCo AND tm.Template = cm.JBTemplate
WHERE x.FT = 'Y';

SELECT c.JCCo, c.Job, s.Contract, s.NewJCCo, s.NewContract, c.Mth, c.CostTrans, c.ActualCost,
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

SELECT c.JCCo, c.Job, c.JBBillMonth, c.JBBillNumber,
       CASE WHEN h.KeyID IS NULL OR verified.LineMatches <> 1 THEN 'BILL LINK NEEDS REVIEW'
            WHEN h.ARTrans IS NULL THEN 'PENDING AR'
            ELSE 'AR INTERFACED' END AS BillEvidence,
       COUNT_BIG(*) AS SourceCostRows
INTO #FTVerifiedSourceBill
FROM #FTSourceCost AS c
LEFT JOIN CV_Viewpoint_Source.dbo.bJBIN AS h ON h.JBCo = c.JCCo AND h.BillMonth = c.JBBillMonth
    AND h.BillNumber = c.JBBillNumber AND h.Contract = c.Contract AND h.BillType IN ('T','B')
OUTER APPLY (
    SELECT COUNT_BIG(*) AS LineMatches
    FROM CV_Viewpoint_Source.dbo.bJBIJ AS b
    JOIN CV_Viewpoint_Source.dbo.bJBID AS d ON d.JBCo = b.JBCo AND d.BillMonth = b.BillMonth
        AND d.BillNumber = b.BillNumber AND d.Line = b.Line AND d.Seq = b.Seq
    WHERE b.JBCo = c.JCCo AND b.JCMonth = c.Mth AND b.JCTrans = c.CostTrans AND b.BillStatus = 1
      AND b.BillMonth = c.JBBillMonth AND b.BillNumber = c.JBBillNumber
) AS verified
WHERE c.JBBillStatus = '1'
GROUP BY c.JCCo, c.Job, c.JBBillMonth, c.JBBillNumber,
       CASE WHEN h.KeyID IS NULL OR verified.LineMatches <> 1 THEN 'BILL LINK NEEDS REVIEW'
            WHEN h.ARTrans IS NULL THEN 'PENDING AR'
            ELSE 'AR INTERFACED' END;

SELECT '02 Historical billed cost evidence' AS ResultSet, BillEvidence,
       COUNT_BIG(*) AS JobBillGroups, SUM(SourceCostRows) AS SourceCostRows
FROM #FTVerifiedSourceBill
GROUP BY BillEvidence ORDER BY BillEvidence;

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
