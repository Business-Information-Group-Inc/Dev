
CREATE VIEW JBTMBillLineTickets AS 
Select d.JBCo, d.BillMonth, d.BillNumber, d.Line, t.KeyID, t.FieldTicket, t.[Description], t.CustomerPO, t.OwnerJobNo, SUM(d.SubTotal) CostTotal, SUM(d.Total) Total
FROM bJBID d 
INNER JOIN bJCCD cd ON d.JBCo = cd.JCCo AND d.BillMonth = cd.JBBillMonth 
	AND d.BillNumber = cd.JBBillNumber AND d.JCMonth = cd.Mth AND d.JCTrans = cd.CostTrans
INNER JOIN dbo.vJCFT t ON t.KeyID = cd.JCFTKeyID
GROUP BY d.JBCo, d.BillMonth, d.BillNumber, d.Line, t.KeyID, t.FieldTicket, t.[Description], t.CustomerPO, t.OwnerJobNo


