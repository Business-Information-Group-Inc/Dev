CREATE PROC [dbo].[vspJCFieldTicketChange]
/***********************************************************
* CREATED BY: Eric Vaterlaus 06/26/2020  VSTS-198508
* MODIFIED BY: 
*			
* USAGE:
* 	Update the JCFTKeyID on a JCCD record to point to different Field ticket record.  Both the current and prior field tickets have to
*   have the same ContractID and the source field ticket has to have a status of 'O'pen or 'R'ejected and the destination field ticket
*   has to have a status of 'O'pen.
*
*
* INPUT PARAMETERS
*   @JCCo			JC Company
*	@JCCDKeyID		Key ID of the JCCD record
*	@FieldTicket	Hte new Field Ticket value.
*
*
* OUTPUT PARAMETERS
*   @msg      		Returns error message
*
* RETURN VALUE
*   0	Success
*   1	Failure
*****************************************************/
(@JCCDKeyID bigint, @FieldTicket int, @msg varchar(255) = null output)
     
AS
SET NOCOUNT ON

DECLARE @rcode int, @JCCo tinyint, @destContract bContract, @srcContract bContract, 
		@srcFieldTicketStatus char(1), @destFieldTicketStatus char(1),
		@destJCFTKeyID bigint, @JBBillStatus char(1), @JBBillMonth bMonth

BEGIN TRY
	-- Check for the contract on the JCCD record.
	SELECT @JCCo = bJCCD.JCCo, @srcContract = bJCJM.Contract, @srcFieldTicketStatus = vJCFT.Status, @JBBillStatus = bJCCD.JBBillStatus, @JBBillMonth = bJCCD.JBBillMonth
	FROM dbo.bJCCD
	INNER JOIN dbo.bJCJM ON bJCCD.JCCo = bJCJM.JCCo AND bJCCD.Job = bJCJM.Job
	LEFT JOIN dbo.vJCFT ON vJCFT.KeyID = bJCCD.JCFTKeyID
	WHERE bJCCD.KeyID = @JCCDKeyID


	IF NOT ISNULL(@srcFieldTicketStatus,'O') IN ('O','R')
	BEGIN
		-- Allow costs that are not billed that are on a Billed ticket to be removed.
		IF NOT ISNULL(@srcFieldTicketStatus,'O') IN ('B') AND @JBBillMonth IS NULL
		BEGIN
  			SELECT @msg = 'Current Field Ticket status is ' + CASE @srcFieldTicketStatus WHEN 'C' THEN 'Closed' WHEN 'A' THEN 'Approved' WHEN 'B' THEN 'Billed' WHEN 'O' THEN 'Open' WHEN 'R' THEN 'Rejected' ELSE @srcFieldTicketStatus END, @rcode = 1
  			GOTO bspexit
		END
	END

	-- Check that the destination Field Ticket is valid
	SELECT @destContract = Contract, @destFieldTicketStatus = Status, @destJCFTKeyID = KeyID 
	FROM dbo.vJCFT WHERE JCCo = @JCCo AND FieldTicket = @FieldTicket
	IF @@ROWCOUNT = 0
	BEGIN
	  	SELECT @msg = 'Field ticket ' + CONVERT(varchar, @FieldTicket) + ' is invalid.' , @rcode = 1
  		GOTO bspexit
	END

	-- Check that both 
	IF NOT @destContract = @srcContract
	BEGIN
		SELECT @msg = 'Field ticket ' + CONVERT(varchar, @FieldTicket) + ' is assigned to contract ' + @destContract, @rcode = 1
  		GOTO bspexit
	END

	IF NOT ISNULL(@destFieldTicketStatus,'O') = 'O'
	BEGIN
  		SELECT @msg = 'Field Ticket ' + CONVERT(varchar, @FieldTicket) + ' status is ' + CASE @destFieldTicketStatus WHEN 'C' THEN 'Closed' WHEN 'A' THEN 'Approved' WHEN 'B' THEN 'Billed' WHEN 'O' THEN 'Open' WHEN 'R' THEN 'Rejected' ELSE @destFieldTicketStatus END, @rcode = 1
  		GOTO bspexit
	END

	UPDATE bJCCD SET JCFTKeyID = @destJCFTKeyID FROM dbo.bJCCD WHERE bJCCD.KeyID = @JCCDKeyID
END TRY
BEGIN CATCH
	SELECT @msg = 'SQL Error: ' +ERROR_MESSAGE(), @rcode = 1 
END CATCH

bspexit:

RETURN @rcode


