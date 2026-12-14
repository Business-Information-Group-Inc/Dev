INSERT #FTCostEvidence (TraceCostID, EvidenceState, BillCompany, BillMonth, BillNumber)
SELECT s.TraceCostID, state.EvidenceState,
       CASE WHEN c.JBBillStatus = '1' THEN h.JBCo END,
       CASE WHEN c.JBBillStatus = '1' THEN h.BillMonth END,
       CASE WHEN c.JBBillStatus = '1' THEN h.BillNumber END
FROM #FTCostScope AS s
JOIN dbo.bJCCD AS c ON c.JCCo = s.JCCo AND c.Job = s.Job AND c.Phase = s.Phase
   AND c.CostType = s.CostType AND c.Mth = s.Mth AND c.CostTrans = s.CostTrans
JOIN dbo.bJCJM AS j ON j.JCCo = c.JCCo AND j.Job = c.Job
JOIN dbo.bJCCM AS cm ON cm.JCCo = j.JCCo AND cm.Contract = j.Contract
LEFT JOIN dbo.bJBTM AS t ON t.JBCo = cm.JCCo AND t.Template = cm.JBTemplate
LEFT JOIN dbo.bJBIN AS h ON h.JBCo = c.JCCo AND h.BillMonth = c.JBBillMonth
   AND h.BillNumber = c.JBBillNumber AND h.Contract = j.Contract AND h.BillType IN ('T','B')
OUTER APPLY (
   SELECT COUNT_BIG(*) AS BridgeRows,
          COUNT_BIG(CASE WHEN d.KeyID IS NOT NULL THEN 1 END) AS MatchingLineRows
   FROM dbo.bJBIJ AS b
   LEFT JOIN dbo.bJBID AS d ON d.JBCo = b.JBCo AND d.BillMonth = b.BillMonth
       AND d.BillNumber = b.BillNumber AND d.Line = b.Line AND d.Seq = b.Seq
       AND b.BillStatus = 1
       AND b.BillMonth = h.BillMonth AND b.BillNumber = h.BillNumber
   WHERE b.JBCo = c.JCCo AND b.JCMonth = c.Mth AND b.JCTrans = c.CostTrans
) AS bridge
CROSS APPLY (VALUES (CASE
   WHEN c.JBBillStatus = '2' AND bridge.MatchingLineRows = 0 THEN 'EXCLUDED'
   WHEN c.JBBillStatus = '1' AND bridge.BridgeRows = 1 AND bridge.MatchingLineRows = 1
       THEN CASE WHEN h.ARTrans IS NOT NULL THEN 'BILLED' ELSE 'IN_PROCESS' END
   WHEN ISNULL(c.JBBillStatus,'0') = '0' AND c.JBBillMonth IS NULL
       AND ISNULL(c.JBBillNumber,0) = 0 AND bridge.BridgeRows = 0 AND t.Template IS NOT NULL
       THEN CASE WHEN c.Source IN ('AP Entry','JC CostAdj','EMRev','PR Entry','JC MatUse','MS Tickets',
                         'IN MatlOrd','AR Receipt','SM WorkOrd',
                         CASE t.IncludePOReceipts WHEN 'Y' THEN 'PO Receipt' END)
                 THEN 'UNBILLED' ELSE 'EXCLUDED' END
   ELSE 'REVIEW' END)) AS state(EvidenceState);
