CREATE proc [dbo].[vspJBBillLineSeqCheckFieldTicketCosts]
/**************************************************************************************
* CREATED BY:     ECV 07/02/2020  VSTS-198508
* MODIFIED By :	  
*
* USAGE:  Checks to see if there are any costs on the JB Bill that have Field Ticket
*         numbers and see if any other costs with these field ticket number are on other
*         bills and if those bills have already been interfaced.
*
* INPUT PARAMETERS
*   JBCo		JB Co to validate against
*   BillMonth	JB BillMonth
*	BillNumber	JB BillNumber
*	Line		JB BillNumber Line
*	Seq			JB BillNumber Line Seq
*
* OUTPUT PARAMETERS
*   @msg	error message if error occurs
* RETURN VALUE
*   0		Success - No costs on this bill have field ticket numbers.
*   1		Failure - Other costs with the same Field Ticket exist on other bills that have been interfaced or are on GL months that have been closed.
*	7		Success Conditional - Costs exist on this bill with field ticket numbers and may exist on other bills, but none of the bills are in closed months or have been interfaced.
*		
**************************************************************************************/
   
(@jbco bCompany = 0, @billmth bMonth,  @billnum int, @billline int, @billseq int, @msg varchar(255) output)

as
set nocount on
   
declare @rcode int, @invstatus char(1), @artrans int, @glclosedmth bMonth
select @rcode = 0
   
if @jbco is null
   	begin
	select @msg = 'Missing JB Company.', @rcode = 1
	goto vspexit
	end
if @billmth is null
   	begin
	select @msg = 'Missing JB BillMonth.', @rcode = 1
	goto vspexit
	end
if @billnum is null
   	begin
	select @msg = 'Missing JB BillNumber.', @rcode = 1
	goto vspexit
	end
if @billline is null
   	begin
	select @msg = 'Missing JB BillNumber Line.', @rcode = 1
	goto vspexit
	end
if @billseq is null
   	begin
	select @msg = 'Missing JB BillNumber Seq.', @rcode = 1
	goto vspexit
	end

/* Field Tickets on lines being deleted. */
DECLARE @FieldTickets AS TABLE (
	JCFTKeyID	int NOT NULL
)

/* Get a list of all FieldTicket numbers on this bill */
INSERT @FieldTickets (JCFTKeyID)
SELECT DISTINCT bJCCD.JCFTKeyID
FROM dbo.bJBID WITH (NOLOCK)
LEFT JOIN dbo.bJCCD WITH (NOLOCK) 
	ON bJCCD.JCCo = bJBID.JBCo 
	and bJCCD.JBBillMonth = bJBID.BillMonth 
	and bJCCD.JBBillNumber = bJBID.BillNumber
	and bJCCD.CostTrans = bJBID.JCTrans
WHERE bJBID.JBCo = @jbco and bJBID.BillMonth = @billmth and bJBID.BillNumber = @billnum and bJBID.Line = @billline and bJBID.Seq = @billseq
AND bJCCD.JCFTKeyID IS NOT NULL

IF @@rowcount = 0
BEGIN
	-- No costs on this bill have a field ticket number
	GOTO vspexit
END

/* Check to see if the costs with a field ticket value exist on a different JB Bill Line Seq then this one. */
IF NOT EXISTS(SELECT 1 from dbo.bJBID WITH (NOLOCK)
	INNER JOIN dbo.bJCCD WITH (NOLOCK) ON bJCCD.JCCo = bJBID.JBCo and bJCCD.JBBillMonth = bJBID.BillMonth and bJCCD.JBBillNumber = bJBID.BillNumber and bJCCD.CostTrans = bJBID.JCTrans
	INNER JOIN @FieldTickets FT ON bJCCD.JCFTKeyID = FT.JCFTKeyID
	WHERE NOT bJBID.BillMonth = @billmth OR NOT bJBID.BillNumber = @billnum OR NOT bJBID.Line = @billline OR NOT bJBID.Seq = @billseq
)
BEGIN
	-- No costs exist on other bills that have the same ticket number as costs on this bill
	GOTO vspexit
END

/* Check to see if and bills that have costs with field ticket numbers that are on this bill are on bills that have been interfaced or are in closed months. */
IF EXISTS(SELECT 1 from dbo.bJBIL WITH (NOLOCK)
	INNER JOIN dbo.bJCCD WITH (NOLOCK) ON bJCCD.JCCo = bJBIL.JBCo and bJCCD.JBBillMonth = bJBIL.BillMonth and bJCCD.JBBillNumber = bJBIL.BillNumber
	INNER JOIN @FieldTickets FT ON bJCCD.JCFTKeyID = FT.JCFTKeyID
	INNER JOIN dbo.bJCCO WITH (NOLOCK) ON bJCCO.JCCo = bJBIL.JBCo
	LEFT JOIN dbo.bJBIN WITH (NOLOCK) ON bJBIN.JBCo = bJBIL.JBCo and bJBIN.BillMonth = bJBIL.BillMonth and bJBIN.BillNumber = bJBIL.BillNumber
	LEFT JOIN dbo.bARCO WITH (NOLOCK) ON bARCO.ARCo = bJCCO.ARCo
	LEFT JOIN dbo.bGLCO jcglco WITH (NOLOCK) ON jcglco.GLCo = bJCCO.GLCo
	LEFT JOIN dbo.bGLCO arglco WITH (NOLOCK) ON arglco.GLCo = bARCO.GLCo
	WHERE (bJBIN.ARTrans IS NOT NULL OR 
		(bJBIL.BillMonth <= jcglco.LastMthSubClsd OR bJBIL.BillMonth <= arglco.LastMthARClsd)
	)
)
BEGIN
	/* A bill related to the field tickets on this bill is in a closed month or has been interfaced. */
	SELECT	@rcode = 1,	-- Failure
			@msg = 'Costs exist with Field Ticket numbers that exist on bills that have been interfaced or are on closed GL months.'
END
ELSE
BEGIN
	SELECT @rcode = 7	-- Success Conditional
END
   
vspexit:

/* Return a list of the field tickets if other records need to be deleted. */
SELECT JCFTKeyID FROM @FieldTickets WHERE @rcode = 7

RETURN @rcode



