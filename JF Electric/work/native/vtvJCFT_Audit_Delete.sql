
/***********************************************************************
*  Object: dbo.vtvJCFT_Audit_Delete
*  Purpose:  This trigger is automatically generated for logging purposes.
*			 do not modify or otherwise change this object as they may be
*			 overwritten without notice.
************************************************************************/
CREATE TRIGGER dbo.vtvJCFT_Audit_Delete ON dbo.vJCFT
AFTER DELETE NOT FOR REPLICATION
AS
--------------------------------------------------------------------------------------
SET NOCOUNT ON
--------------------------------------------------------------------------------------
IF NOT EXISTS (SELECT 1 FROM deleted) RETURN;
--------------------------------------------------------------------------------------
/***TRIGGER_BYPASS_START***/    /***TRIGGER_BYPASS_END***/
--------------------------------------------------------------------------------------

--------------------------------------------------------------------------------------

--------------------------------------------------------------------------------------
BEGIN TRY
	;WITH Updates AS
	(
		SELECT	deleted.[KeyID]
				,x.FieldName AS FieldName
				,x.OldValue  AS OldValue
				,x.NewValue  AS NewValue
				
		FROM	deleted
				CROSS APPLY (
							SELECT 'Address',		CONVERT(VARCHAR(MAX), deleted.[Address]), NULL
									UNION ALL 		SELECT 'ApprovedBy',		CONVERT(VARCHAR(MAX), deleted.[ApprovedBy]), NULL
									UNION ALL 		SELECT 'City',		CONVERT(VARCHAR(MAX), deleted.[City]), NULL
									UNION ALL 		SELECT 'Contact',		CONVERT(VARCHAR(MAX), deleted.[Contact]), NULL
									UNION ALL 		SELECT 'Contract',		CONVERT(VARCHAR(MAX), deleted.[Contract]), NULL
									UNION ALL 		SELECT 'Country',		CONVERT(VARCHAR(MAX), deleted.[Country]), NULL
									UNION ALL 		SELECT 'CreatedBy',		CONVERT(VARCHAR(MAX), deleted.[CreatedBy]), NULL
									UNION ALL 		SELECT 'CustomerPO',		CONVERT(VARCHAR(MAX), deleted.[CustomerPO]), NULL
									UNION ALL 		SELECT 'DateApproved',		CONVERT(VARCHAR(MAX), deleted.[DateApproved]), NULL
									UNION ALL 		SELECT 'DateCreated',		CONVERT(VARCHAR(MAX), deleted.[DateCreated]), NULL
									UNION ALL 		SELECT 'Description',		CONVERT(VARCHAR(MAX), deleted.[Description]), NULL
									UNION ALL 		SELECT 'FieldTicket',		CONVERT(VARCHAR(MAX), deleted.[FieldTicket]), NULL
									UNION ALL 		SELECT 'JBBillMonth',		CONVERT(VARCHAR(MAX), deleted.[JBBillMonth]), NULL
									UNION ALL 		SELECT 'JBBillNumber',		CONVERT(VARCHAR(MAX), deleted.[JBBillNumber]), NULL
									UNION ALL 		SELECT 'JC Company',		CONVERT(VARCHAR(MAX), deleted.[JCCo]), NULL
									UNION ALL 		SELECT 'OrderedBy',		CONVERT(VARCHAR(MAX), deleted.[OrderedBy]), NULL
									UNION ALL 		SELECT 'OwnerJobNo',		CONVERT(VARCHAR(MAX), deleted.[OwnerJobNo]), NULL
									UNION ALL 		SELECT 'Phone',		CONVERT(VARCHAR(MAX), deleted.[Phone]), NULL
									UNION ALL 		SELECT 'State',		CONVERT(VARCHAR(MAX), deleted.[State]), NULL
									UNION ALL 		SELECT 'Status',		CONVERT(VARCHAR(MAX), deleted.[Status]), NULL
									UNION ALL 		SELECT 'Zip',		CONVERT(VARCHAR(MAX), deleted.[Zip]), NULL
							) AS x(FieldName, OldValue, NewValue )
		
		WHERE (x.OldValue <> x.NewValue OR (x.OldValue IS NULL AND x.NewValue IS NOT NULL) OR (x.OldValue IS NOT NULL AND x.NewValue IS NULL)) 
	)
	INSERT dbo.bHQMA (TableName
						,KeyString
						,Co
						,RecType
						,FieldName
						,OldValue
						,NewValue
						
						,[DateTime]
						,UserName)
	
	SELECT	'vJCFT'
			,'<KeyString [Contract] = "' + REPLACE(CONVERT(VARCHAR(MAX),ISNULL(d.[Contract],'')),'"', '&quot;') + '" [FieldTicket] = "' + REPLACE(CONVERT(VARCHAR(MAX),ISNULL(d.[FieldTicket],'')),'"', '&quot;') + '" [JC Company] = "' + REPLACE(CONVERT(VARCHAR(MAX),ISNULL(d.[JCCo],'')),'"', '&quot;') + '" />'
			,d.JCCo
			,'D'
			,u.FieldName
			,u.OldValue
			,u.NewValue
			
			,GETDATE()
			,ORIGINAL_LOGIN()
	FROM Updates u
	JOIN deleted d ON d.[KeyID] = u.[KeyID]
    
	--------------------------------------------------------------------------------------
	
	--------------------------------------------------------------------------------------

END TRY
BEGIN CATCH
	DECLARE	@ErrorMessage	NVARCHAR(4000),
			@ErrorSeverity	INT;

	SELECT	@ErrorMessage ='Error ' + ISNULL(ERROR_MESSAGE(), '') + ' IN [dbo].[dbo.vtvJCFT_Audit_Delete] trigger',
			@ErrorSeverity = ERROR_SEVERITY();

	RAISERROR(@ErrorMessage, @ErrorSeverity, 1);
END CATCH;
--------------------------------------------------------------------------------------
