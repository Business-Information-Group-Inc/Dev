
-- =============================================
-- Author:		Eric Vaterlaus
-- Create date: 06/02/2020
-- Description:	Get the next JC Field Ticket number.
-- Modified:
-- =============================================

CREATE PROCEDURE [dbo].[vspJCFieldTicketGetNextNumber]
	@JCCo AS bCompany, 
	@NextFieldTicket int OUTPUT, 
	@msg AS varchar(255) = NULL OUTPUT
AS
BEGIN
	-- SET NOCOUNT ON added to prevent extra result sets from
	-- interfering with SELECT statements.
	SET NOCOUNT ON;
	
	SET @NextFieldTicket = 1;

	IF (@JCCo IS NULL)
	BEGIN
		SET @msg = 'Missing JC Company!';
		RETURN 1;
	END

	-- Check for the NextFieldTicket value set in bJCCO.
	BEGIN TRY
		SELECT @NextFieldTicket = NextFieldTicket FROM dbo.bJCCO WHERE JCCo = @JCCo;
		IF @NextFieldTicket IS NOT NULL
		BEGIN
			WHILE EXISTS (SELECT 1 FROM dbo.vJCFT WHERE JCCo=@JCCo and FieldTicket = @NextFieldTicket)
			BEGIN
				SET @NextFieldTicket = @NextFieldTicket + 1;
				UPDATE dbo.bJCCO SET NextFieldTicket = @NextFieldTicket WHERE JCCo = @JCCo;
			END
		END
		ELSE
		-- Get the maximum Field Ticket value from vJCFT table.
		BEGIN
			SELECT @NextFieldTicket = ISNULL(MAX(FieldTicket), 0) + 1
			FROM dbo.vJCFT
			WHERE JCCo = @JCCo;
		END
	END TRY
	BEGIN CATCH
		SELECT @msg = ERROR_MESSAGE();
		RETURN 1
	END CATCH
    
    RETURN 0;
END


