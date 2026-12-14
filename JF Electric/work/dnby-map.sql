SET NOCOUNT ON;

SELECT cm.Customer, cm.JCCo, cm.Contract, cm.JBTemplate, j.Job, j.ProjectMgr,
       CONVERT(varchar(30),cm.udOwnerPO) AS LegacyPO,
       x.NewJCCo, x.NewContract, dest.KeyID AS TargetContractKey,
       jobs.AllTargetJobs, jobs.SamePM, jobs.CandidateJob,
       po.KeyID AS TargetPOKey
INTO #FTLegacyMap
FROM CV_Viewpoint_Source.dbo.bJCCM AS cm
JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo = cm.JCCo AND j.Contract = cm.Contract
LEFT JOIN dbo.budCrossRefContracts AS x ON x.OldJCCo = cm.JCCo AND x.OldContract = cm.Contract COLLATE DATABASE_DEFAULT
LEFT JOIN dbo.bJCCM AS dest ON dest.JCCo = x.NewJCCo AND dest.Contract = x.NewContract
LEFT JOIN dbo.vJCCMPO AS po ON po.JCCo = x.NewJCCo AND po.Contract = x.NewContract
    AND po.CustomerPO = CONVERT(varchar(30),cm.udOwnerPO) COLLATE DATABASE_DEFAULT
OUTER APPLY (
    SELECT COUNT_BIG(*) AS AllTargetJobs,
           COUNT_BIG(CASE WHEN w.PMMatches = 1 THEN 1 END) AS SamePM,
           MIN(CASE WHEN w.PMMatches = 1 THEN w.Job END) AS CandidateJob
    FROM (
        SELECT dj.Job, CASE WHEN dj.ProjectMgr = j.ProjectMgr THEN 1 ELSE 0 END AS PMMatches
        FROM dbo.bJCJM AS dj WHERE dj.JCCo = x.NewJCCo AND dj.Contract = x.NewContract
    ) AS w
) AS jobs
WHERE cm.JCCo = 1 AND cm.Customer IN (1355,1356)
  AND cm.ContractStatus = '1' AND cm.DefaultBillType = 'T';

SELECT '01 Source-scope mapping coverage' AS ResultSet, Customer,
       CASE WHEN LegacyPO IS NULL THEN 'NULL PO' ELSE 'NON-NULL PO' END AS POFilter,
       COUNT_BIG(DISTINCT Contract) AS LegacyContracts, COUNT_BIG(*) AS LegacyJobs,
       COUNT_BIG(DISTINCT CASE WHEN NewJCCo IS NOT NULL AND NewContract IS NOT NULL THEN Contract END) AS CrosswalkContracts,
       COUNT_BIG(DISTINCT TargetContractKey) AS ExistingTargetContracts,
       COUNT_BIG(CASE WHEN SamePM = 1 THEN 1 END) AS JobsWithOneSameNumberPM,
       COUNT_BIG(CASE WHEN SamePM > 1 THEN 1 END) AS JobsWithMultipleSameNumberPM,
       COUNT_BIG(CASE WHEN TargetPOKey IS NOT NULL THEN 1 END) AS JobsWithPOAtTargetContract
FROM #FTLegacyMap
GROUP BY Customer, CASE WHEN LegacyPO IS NULL THEN 'NULL PO' ELSE 'NON-NULL PO' END
ORDER BY Customer, POFilter;

SELECT TOP (8) '02 AR-interfaced DNBY costs with existing tickets' AS ResultSet, c.Job, c.Mth, c.CostTrans,
       h.BillMonth, h.BillNumber, h.ARTrans, b.Line, b.Seq,
       f.KeyID AS TicketKeyID, f.FieldTicket, f.Status, f.JBBillMonth, f.JBBillNumber
FROM dbo.vJCFT AS f
JOIN dbo.bJCCD AS c ON c.JCFTKeyID = f.KeyID
JOIN dbo.bJBIN AS h ON h.JBCo = c.JCCo AND h.BillMonth = c.JBBillMonth AND h.BillNumber = c.JBBillNumber
    AND h.Contract = f.Contract
JOIN dbo.bJBIJ AS b ON b.JBCo = h.JBCo AND b.BillMonth = h.BillMonth AND b.BillNumber = h.BillNumber
    AND b.JCMonth = c.Mth AND b.JCTrans = c.CostTrans AND b.BillStatus = 1
JOIN dbo.bJBID AS d ON d.JBCo = b.JBCo AND d.BillMonth = b.BillMonth AND d.BillNumber = b.BillNumber
    AND d.Line = b.Line AND d.Seq = b.Seq
WHERE f.JCCo = 130 AND c.JCCo = f.JCCo AND c.JBBillStatus = '1'
  AND h.BillType IN ('T','B') AND h.ARTrans IS NOT NULL;

SELECT '03 Sample ticket references and source fields' AS ResultSet, tk.FieldTicket,
       tk.KeyID, tk.Status, tk.Contract, tk.TicketJob, tk.JBBillMonth, tk.JBBillNumber,
       po.KeyID AS CustomerPOKey, cost.Job, cost.JBBillStatus, COUNT_BIG(*) AS CostRows
FROM dbo.vJCFT AS tk
JOIN dbo.bJCCD AS cost ON cost.JCFTKeyID = tk.KeyID AND cost.JCCo = tk.JCCo
LEFT JOIN dbo.vJCCMPO AS po ON po.JCCo = tk.JCCo AND po.Contract = tk.Contract AND po.CustomerPO = tk.CustomerPO
WHERE tk.JCCo = 130 AND tk.Contract = '2000000.'
  AND (tk.FieldTicket = 53 OR tk.FieldTicket IN (
       SELECT TOP (1) t.FieldTicket FROM dbo.vJCFT AS t
       WHERE t.JCCo = tk.JCCo AND t.Contract = tk.Contract AND t.Status = 'O'
       ORDER BY t.FieldTicket))
GROUP BY tk.FieldTicket, tk.KeyID, tk.Status, tk.Contract, tk.TicketJob, tk.JBBillMonth, tk.JBBillNumber,
       po.KeyID, cost.Job, cost.JBBillStatus
ORDER BY tk.FieldTicket, cost.Job, cost.JBBillStatus;
