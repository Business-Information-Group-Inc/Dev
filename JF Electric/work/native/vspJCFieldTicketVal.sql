CREATE PROC [dbo].[vspJCFieldTicketVal]
/***********************************************************
* CREATED BY: Eric Vaterlaus 04/24/2020
* MODIFIED BY:
*			
* USAGE:
* 	Validate field for a valid field ticket number
*
* INPUT PARAMETERS
*   @JCCo			Job Company
*	@Job			Job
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
 @Job			bJob,
 @FieldTicket	int,
 @JCFTKeyID		bigint OUTPUT,
 @msg varchar(60) = null output)
     
AS
SET NOCOUNT ON


DECLARE @rcode int, @Status char(1)
SET @rcode = 0

IF @JCCo IS NULL
BEGIN
	SELECT @msg = 'JCCo is required.'
	RETURN 1
END

IF @Job IS NULL
BEGIN
	SELECT @msg = 'Job is required.'
	RETURN 1
END

IF @FieldTicket IS NULL
BEGIN
	SELECT @msg = ''
	RETURN 0
END


SELECT @msg = LEFT(JCFT.Description,30), @Status = JCFT.Status, @JCFTKeyID = JCFT.KeyID
FROM JCJM with (nolock)
INNER JOIN JCFT with (nolock) ON JCFT.JCCo = JCJM.JCCo AND JCFT.Contract = JCJM.Contract
WHERE JCJM.JCCo = @JCCo AND JCJM.Job = @Job AND JCFT.FieldTicket = @FieldTicket

IF @@ROWCOUNT = 0
BEGIN
	SELECT @msg = 'Invalid field ticket number '+CONVERT(varchar, @FieldTicket)+' JCCo:'+ISNULL(CONVERT(varchar, @JCCo),'NULL')+' Job:'+ISNULL(@Job,'NULL')
	RETURN 1
END

IF NOT @Status = 'O'
BEGIN
	SELECT @msg = 'Field ticket '+CONVERT(varchar, @FieldTicket)+' status is not open. JCCo:'+ISNULL(CONVERT(varchar, @JCCo),'NULL')+' Job:'+ISNULL(@Job,'NULL')
	RETURN 1
END

bspexit:
return @rcode



