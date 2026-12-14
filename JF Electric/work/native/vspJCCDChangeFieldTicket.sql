CREATE PROC [dbo].[vspJCCDChangeFieldTicket]
/***********************************************************
* CREATED BY: Eric Vaterlaus 06/03/2020
* MODIFIED BY: 
*			
* USAGE:
* 	Update the JCFTKeyID column to the JCFTKeyID value of the JCCD records that match the provided KeyIDs
*
* INPUT PARAMETERS
*   @JCCo       JC Company
*   @JCFTKeyID  JC Field Ticket KeyID to update JCCD with
*   @KeyIDs     JCCD KeyIDs of records to update
*
*
* OUTPUT PARAMETERS
*   @msg      	Returns records updated or error message
*
* RETURN VALUE
*   0	Success
*   1	Failure
*****************************************************/
(@JCCo tinyint, @JCFTKeyID bigint = NULL, @KeyIDs tvpBigIntValues READONLY, @ClearFieldTicket bYN = 'N', @msg varchar(255) = null output)
     
AS
SET NOCOUNT ON

DECLARE @rcode int = 0

IF @ClearFieldTicket='N' AND NOT EXISTS(SELECT 1 FROM dbo.vJCFT WHERE KeyID = @JCFTKeyID)
BEGIN
	SELECT @rcode = 1, @msg = 'Invalid field ticket.'
	GOTO subend
END

BEGIN TRY
	UPDATE c SET JCFTKeyID = CASE WHEN @ClearFieldTicket = 'Y' THEN NULL ELSE @JCFTKeyID END
	FROM JCCD c
	INNER JOIN JCJM j with (nolock) ON j.JCCo = c.JCCo and j.Job = c.Job
	LEFT JOIN JCFT xf with (nolock) ON xf.KeyID = c.JCFTKeyID
	LEFT JOIN JCFT nf with (nolock) ON nf.KeyID = @JCFTKeyID
	WHERE c.KeyID IN (SELECT ID FROM @KeyIDs)
	AND ISNULL(nf.Status,'O') IN ('O') -- New Field Ticket status must be Open
	AND ISNULL(xf.Status,'O') IN ('O','R') -- Old Field Ticket status must be Open or Rejected, or not exist
	AND NOT ISNULL(c.JCFTKeyID, -1) = ISNULL(@JCFTKeyID, -1) -- Field ticket value has to be different to update
	AND (@ClearFieldTicket = 'Y' OR (j.JCCo = nf.JCCo AND j.Contract = nf.Contract)) -- Contract on Field Ticket must match contract on Cost line.

	SELECT @msg = CONVERT(varchar, @@ROWCOUNT)
END TRY
BEGIN CATCH
	SELECT @rcode = 1, @msg = ERROR_MESSAGE()
	GOTO subend
END CATCH

subend:
RETURN @rcode


