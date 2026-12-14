CREATE PROC [dbo].[vspJCFieldTicketContractVal]
/***********************************************************
* CREATED BY: Eric Vaterlaus 04/24/2020  VSTS-198508
* MODIFIED BY:
*			
* USAGE:
* 	Validate field for a valid field ticket number
*
* INPUT PARAMETERS
*   @JCCo			Job Company
*	@Contract		Contract
*	@FieldTicket	Field Ticket number
*
* OUTPUT PARAMETERS
*   @msg      		Returns error message
*
* RETURN VALUE
*   0	Success
*   1	Failure
*****************************************************/
(@JCCo			bCompany,
 @Contract		bContract,
 @FieldTicket	int,
 @ValidStatuses varchar(5) = NULL,
 @JCFTKeyID		bigint OUTPUT,
 @MustExist		bYN = 'Y',
 @msg varchar(60) = null output)
     
AS
SET NOCOUNT ON

DECLARE @destContract bContract

DECLARE @rcode int, @Status char(1)
SET @rcode = 0

IF @JCCo IS NULL
BEGIN
	SELECT @msg = 'JCCo is required.'
	RETURN 1
END

IF @Contract IS NULL
BEGIN
	SELECT @msg = 'Contract is required.'
	RETURN 1
END

IF @FieldTicket IS NULL
BEGIN
	SELECT @msg = ''
	RETURN 0
END

SELECT @msg = LEFT(JCFT.Description,30), @Status = JCFT.Status, @JCFTKeyID = JCFT.KeyID, @destContract = Contract
FROM JCFT with (nolock)
WHERE JCFT.JCCo = @JCCo AND JCFT.FieldTicket = @FieldTicket

IF @@ROWCOUNT = 0 
BEGIN
	IF @MustExist='Y'
	BEGIN
  		SELECT @msg = 'Field ticket ' + CONVERT(varchar, @FieldTicket) + ' is invalid.' , @rcode = 1  		
	END
	GOTO bspexit
END

IF NOT @destContract = @Contract
BEGIN
	SELECT @msg = 'Field ticket ' + CONVERT(varchar, @FieldTicket) + ' is assigned to contract ' + @destContract, @rcode = 1
  	GOTO bspexit
END

IF @ValidStatuses IS NOT NULL AND CHARINDEX(@Status, @ValidStatuses)=0
BEGIN
  	SELECT @rcode = 1, @msg = 'Field Ticket ' + CONVERT(varchar, @FieldTicket) + ' status is ' + DDCI.DisplayValue
	FROM DDCI 
	WHERE ComboType='JCFieldTicketStatus' AND DatabaseValue=@Status
  	GOTO bspexit
END

bspexit:
return @rcode


