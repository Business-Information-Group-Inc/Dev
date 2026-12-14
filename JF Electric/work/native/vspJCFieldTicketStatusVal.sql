CREATE PROC [dbo].[vspJCFieldTicketStatusVal]
/***********************************************************
* CREATED BY: Eric Vaterlaus 07/02/2020  VSTS-198508
* MODIFIED BY: 
*		ECV 08/19/2020 VSTS-198506 Added check for Field Ticket on open PO Receipt batch.
*		ECV 03/03/2021 VSTS-309821 Added check for Field Ticket on open IN Material Order batch. Changed use Tables instead of Views in case user doesn't have acecss to the view.
*			
* USAGE:
* 	Validate a change to the Field Ticket status
*
* INPUT PARAMETERS
*   @JCCo			JC Company
*	@FieldTicket	JC Field Ticket
*	@Status			Field Ticket Status
*
*
* OUTPUT PARAMETERS
*   @msg      		Returns error message
*
* RETURN VALUE
*   0	Success
*   1	Failure
*****************************************************/
(@JCCo tinyint, @FieldTicket int, @Status char(1), @msg varchar(255) = null output)
     
AS
SET NOCOUNT ON

DECLARE @rcode int

SELECT @rcode = 0 , @msg = ''

IF @Status = 'B'
BEGIN
	SELECT @rcode = 1, @msg = 'Status can only be set to Billed by the Job Billing process.';
	GOTO bspexit
END

IF EXISTS(SELECT 1 FROM JCFT WHERE JCCo = @JCCo AND FieldTicket = @FieldTicket AND [Status]='B')
BEGIN
	SELECT @rcode = 1, @msg = 'Status can only be changed from Billed by the Job Billing process.';
	GOTO bspexit
END

IF @Status IN ('C','A','R') AND EXISTS(SELECT 1 FROM dbo.bEMBF WHERE JCCo = @JCCo AND (FieldTicket = @FieldTicket OR OldFieldTicket = @FieldTicket))
BEGIN
	SELECT @rcode = 1, @msg = 'Records with this field ticket exist in open EM Usage batches.';
	GOTO bspexit
END

IF @Status IN ('C','A','R') AND EXISTS(SELECT 1 FROM dbo.bPRTB WHERE JCCo = @JCCo AND (FieldTicket = @FieldTicket OR OldFieldTicket = @FieldTicket))
BEGIN
	SELECT @rcode = 1, @msg = 'Records with this field ticket exist in open PR Timecard batches.';
	GOTO bspexit
END

IF @Status IN ('C','A','R') AND EXISTS(SELECT 1 FROM dbo.bAPLB WHERE JCCo = @JCCo AND (FieldTicket = @FieldTicket OR OldFieldTicket = @FieldTicket))
BEGIN
	SELECT @rcode = 1, @msg = 'Records with this field ticket exist in open AP Transaction Entry batches.';
	GOTO bspexit
END

IF @Status IN ('C','A','R') AND EXISTS(SELECT 1 FROM dbo.bPOIB WHERE JCCo = @JCCo AND (FieldTicket = @FieldTicket OR OldFieldTicket = @FieldTicket))
BEGIN
	SELECT @rcode = 1, @msg = 'Records with this field ticket exist in open PO Purchase Order batches.';
	GOTO bspexit
END

IF @Status IN ('C','A','R') AND EXISTS(SELECT 1 FROM dbo.bAPUL WHERE JCCo = @JCCo AND FieldTicket = @FieldTicket)
BEGIN
	SELECT @rcode = 1, @msg = 'Records with this field ticket exist on an open AP Unapproved Invoice.';
	GOTO bspexit
END

IF @Status IN ('C','A','R') AND EXISTS(SELECT 1 FROM dbo.bJCCB WHERE Co = @JCCo AND FieldTicket = @FieldTicket AND Source='JC MatUse')
BEGIN
	SELECT @rcode = 1, @msg = 'Records with this field ticket exist in an open JC Material Usage batch.';
	GOTO bspexit
END

IF @Status IN ('C','A','R') AND EXISTS(SELECT 1 FROM dbo.bJCCB WHERE Co = @JCCo AND FieldTicket = @FieldTicket AND Source='JC CostAdj')
BEGIN
	SELECT @rcode = 1, @msg = 'Records with this field ticket exist in an open JC Cost Adjustment batch.';
	GOTO bspexit
END

IF @Status IN ('C','A','R') 
	AND EXISTS(SELECT 1 FROM dbo.bPORB PORB 
		INNER JOIN dbo.vPOItemLine pl ON pl.JCCo = PORB.Co AND pl.PO = PORB.PO AND pl.POItem = PORB.POItem AND pl.POItemLine = PORB.POItemLine 
		LEFT JOIN dbo.vPOItemLine opl ON opl.JCCo = PORB.Co AND opl.PO = PORB.OldPO AND opl.POItem = PORB.OldPOItem AND opl.POItemLine = PORB.OldPOItemLine
		WHERE Co = @JCCo AND (pl.FieldTicket = @FieldTicket OR ISNULL(opl.FieldTicket,0) = @FieldTicket))
BEGIN
	SELECT @rcode = 1, @msg = 'Records with this field ticket exist in an open PO Receipts batch.';
	GOTO bspexit
END

IF @Status IN ('C','A','R') AND EXISTS(SELECT 1 FROM dbo.bINIB WHERE Co = @JCCo AND FieldTicket = @FieldTicket)
BEGIN
	SELECT @rcode = 1, @msg = 'Records with this field ticket exist in an open IN Material Order batch.';
	GOTO bspexit
END

bspexit:
return @rcode


