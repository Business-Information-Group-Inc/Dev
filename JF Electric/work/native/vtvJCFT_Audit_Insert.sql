
/***********************************************************************
*  Object: dbo.vtvJCFT_Audit_Insert
*  Purpose:  This trigger is automatically generated for logging purposes.
*			 do not modify or otherwise change this object as they may be
*			 overwritten without notice.
************************************************************************/
CREATE TRIGGER dbo.vtvJCFT_Audit_Insert ON dbo.vJCFT
AFTER INSERT NOT FOR REPLICATION
AS
--------------------------------------------------------------------------------------
SET NOCOUNT ON
--------------------------------------------------------------------------------------
IF NOT EXISTS (SELECT 1 FROM inserted) RETURN;
--------------------------------------------------------------------------------------
/***TRIGGER_BYPASS_START***/    /***TRIGGER_BYPASS_END***/
--------------------------------------------------------------------------------------

--------------------------------------------------------------------------------------

--------------------------------------------------------------------------------------
BEGIN TRY
	;WITH Updates AS
	(
		SELECT	inserted.[KeyID]
				,x.FieldName AS FieldName
				,x.OldValue  AS OldValue
				,x.NewValue  AS NewValue
				
		FROM	inserted
				CROSS APPLY (
							SELECT 'Address',		NULL, CONVERT(VARCHAR(MAX), inserted.[Address])
									UNION ALL 		SELECT 'ApprovedBy',		NULL, CONVERT(VARCHAR(MAX), inserted.[ApprovedBy])
									UNION ALL 		SELECT 'City',		NULL, CONVERT(VARCHAR(MAX), inserted.[City])
									UNION ALL 		SELECT 'Contact',		NULL, CONVERT(VARCHAR(MAX), inserted.[Contact])
									UNION ALL 		SELECT 'Contract',		NULL, CONVERT(VARCHAR(MAX), inserted.[Contract])
									UNION ALL 		SELECT 'Country',		NULL, CONVERT(VARCHAR(MAX), inserted.[Country])
									UNION ALL 		SELECT 'CreatedBy',		NULL, CONVERT(VARCHAR(MAX), inserted.[CreatedBy])
									UNION ALL 		SELECT 'CustomerPO',		NULL, CONVERT(VARCHAR(MAX), inserted.[CustomerPO])
									UNION ALL 		SELECT 'DateApproved',		NULL, CONVERT(VARCHAR(MAX), inserted.[DateApproved])
									UNION ALL 		SELECT 'DateCreated',		NULL, CONVERT(VARCHAR(MAX), inserted.[DateCreated])
									UNION ALL 		SELECT 'Description',		NULL, CONVERT(VARCHAR(MAX), inserted.[Description])
									UNION ALL 		SELECT 'FieldTicket',		NULL, CONVERT(VARCHAR(MAX), inserted.[FieldTicket])
									UNION ALL 		SELECT 'JBBillMonth',		NULL, CONVERT(VARCHAR(MAX), inserted.[JBBillMonth])
									UNION ALL 		SELECT 'JBBillNumber',		NULL, CONVERT(VARCHAR(MAX), inserted.[JBBillNumber])
									UNION ALL 		SELECT 'JC Company',		NULL, CONVERT(VARCHAR(MAX), inserted.[JCCo])
									UNION ALL 		SELECT 'OrderedBy',		NULL, CONVERT(VARCHAR(MAX), inserted.[OrderedBy])
									UNION ALL 		SELECT 'OwnerJobNo',		NULL, CONVERT(VARCHAR(MAX), inserted.[OwnerJobNo])
									UNION ALL 		SELECT 'Phone',		NULL, CONVERT(VARCHAR(MAX), inserted.[Phone])
									UNION ALL 		SELECT 'State',		NULL, CONVERT(VARCHAR(MAX), inserted.[State])
									UNION ALL 		SELECT 'Status',		NULL, CONVERT(VARCHAR(MAX), inserted.[Status])
									UNION ALL 		SELECT 'Zip',		NULL, CONVERT(VARCHAR(MAX), inserted.[Zip])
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
			,'<KeyString [Contract] = "' + REPLACE(CONVERT(VARCHAR(MAX),ISNULL(i.[Contract],'')),'"', '&quot;') + '" [FieldTicket] = "' + REPLACE(CONVERT(VARCHAR(MAX),ISNULL(i.[FieldTicket],'')),'"', '&quot;') + '" [JC Company] = "' + REPLACE(CONVERT(VARCHAR(MAX),ISNULL(i.[JCCo],'')),'"', '&quot;') + '" />'
			,i.JCCo
			,'A'
			,u.FieldName
			,u.OldValue
			,u.NewValue
			
			,GETDATE()
			,ORIGINAL_LOGIN()
	FROM Updates u
	JOIN inserted i ON i.[KeyID] = u.[KeyID]
    
	--------------------------------------------------------------------------------------
	
	--------------------------------------------------------------------------------------

END TRY
BEGIN CATCH
	DECLARE	@ErrorMessage	NVARCHAR(4000),
			@ErrorSeverity	INT;

	SELECT	@ErrorMessage ='Error ' + ISNULL(ERROR_MESSAGE(), '') + ' IN [dbo].[dbo.vtvJCFT_Audit_Insert] trigger',
			@ErrorSeverity = ERROR_SEVERITY();

	RAISERROR(@ErrorMessage, @ErrorSeverity, 1);
END CATCH;
--------------------------------------------------------------------------------------
