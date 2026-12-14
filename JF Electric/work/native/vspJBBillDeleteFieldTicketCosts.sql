CREATE proc [dbo].[vspJBBillDeleteFieldTicketCosts]
/**************************************************************************************
* CREATED BY:     ECV 07/04/2020 VSTS-198508
* MODIFIED By :	  
*
* USAGE:  Delete all JB Bill detail lines that have a Field Ticket values in list
*
* INPUT PARAMETERS
*   @fieldticketlist	Table Variable with list of JCFTKeyID values
*
* OUTPUT PARAMETERS
*   @msg	error message if error occurs
* RETURN VALUE
*   0		Success - records will successfully deleted.
*   1		Failure - A SQL Error occurred.
*		
**************************************************************************************/
   
(@fieldticketlist dbo.tvpBigIntValues READONLY, @msg varchar(255) output)

AS
SET NOCOUNT ON
   
declare @rcode int, @billmonth bMonth, @billnumber int, @fieldticket int

select @rcode = 0
	
BEGIN TRY
	--Check to see if the ticket is used on any interfaced bills.
	SELECT TOP 1 @billmonth = bJBIN.BillMonth, @billnumber = bJBIN.BillNumber, @fieldticket = vJCFT.FieldTicket
	FROM dbo.bJBID WITH (NOLOCK) 
	INNER JOIN dbo.bJBIN WITH (NOLOCK) ON bJBIN.JBCo = bJBID.JBCo AND bJBIN.BillMonth = bJBID.BillMonth
		AND bJBIN.BillNumber = bJBID.BillNumber 
	INNER JOIN bJCCD WITH (NOLOCK) ON bJCCD.JCCo = bJBID.JBCo AND bJCCD.JBBillMonth = bJBID.BillMonth
		AND bJCCD.JBBillNumber = bJBID.BillNumber AND bJCCD.CostTrans = bJBID.JCTrans
	INNER JOIN @fieldticketlist ft ON ft.ID = bJCCD.JCFTKeyID
	INNER JOIN dbo.vJCFT WITH (NOLOCK) ON vJCFT.KeyID = ft.ID
	WHERE bJBIN.InvStatus = 'I'

	IF @@ROWCOUNT = 0
	BEGIN
		DELETE bJBID 
		FROM dbo.bJBID
		INNER JOIN bJCCD ON bJCCD.JCCo = bJBID.JBCo AND bJCCD.JBBillMonth = bJBID.BillMonth
			AND bJCCD.JBBillNumber = bJBID.BillNumber AND bJCCD.CostTrans = bJBID.JCTrans
		INNER JOIN @fieldticketlist ft ON ft.ID = bJCCD.JCFTKeyID
	END
	ELSE
	BEGIN
		SELECT @rcode = 1, @msg = 'Ticket ' + CONVERT(VARCHAR, @fieldticket) + ' is used on interfaced bill. Month: ' + LEFT(CONVERT(varchar, @billmonth, 101),2)+'/'+RIGHT(CONVERT(VARCHAR, @billmonth, 101),2) + ' Number: ' + CONVERT(VARCHAR, @billnumber)
	END
END TRY

BEGIN CATCH
	SELECT @rcode = 1, @msg = ERROR_MESSAGE()
END CATCH

RETURN @rcode

