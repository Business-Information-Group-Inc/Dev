CREATE PROC [dbo].[vspJCCMPOVal]
/***********************************************************
* CREATED BY: Eric Vaterlaus 07/02/2020  VSTS-198508
* MODIFIED BY: 
*			
* USAGE:
* 	Validate the Customer PO for JC Field Ticket
*
* INPUT PARAMETERS
*   @JCCo			JC Company
*	@Contract		Contract
*	@CustomerPO		Customer PO
*	@ActiveOnly		Y/N
*
*
* OUTPUT PARAMETERS
*   @msg      		Returns error message
*
* RETURN VALUE
*   0	Success
*   1	Failure
*****************************************************/
(@JCCo tinyint, @Contract bContract, @CustomerPO varchar(30), @ActiveOnly char(1)='Y', @SeparateInvoiceYN bYN OUTPUT, @msg varchar(255) = null output)
     
AS
SET NOCOUNT ON

DECLARE @rcode int, @InactiveYN bYN

SELECT @rcode = 0 , @msg = ''

IF @JCCo IS NULL
BEGIN
	SELECT @rcode = 1, @msg = 'JCCo required.';
	GOTO bspexit
END

IF @Contract IS NULL
BEGIN
	SELECT @rcode = 1, @msg = 'Contract required.';
	GOTO bspexit
END

SELECT @msg = Description, @InactiveYN = InactiveYN, @SeparateInvoiceYN = SeparateInvoiceYN FROM dbo.vJCCMPO WHERE JCCo = @JCCo AND Contract = @Contract AND CustomerPO = @CustomerPO
IF @@rowcount = 0
BEGIN
	SELECT @rcode = 1, @msg = 'Invalid customer PO.'
	GOTO bspexit
END

IF @InactiveYN = 'Y' AND @ActiveOnly='Y'
BEGIN
	SELECT @rcode = 1, @msg = 'Customer PO is inactive.'
	GOTO bspexit
END

bspexit:
return @rcode


