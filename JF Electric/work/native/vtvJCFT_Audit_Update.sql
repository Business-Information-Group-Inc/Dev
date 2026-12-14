
/***********************************************************************
*  Object: dbo.vtvJCFT_Audit_Update
*  Purpose:  This trigger is automatically generated for logging purposes.
*			 do not modify or otherwise change this object as they may be
*			 overwritten without notice.
************************************************************************/
CREATE TRIGGER dbo.vtvJCFT_Audit_Update ON dbo.vJCFT
AFTER UPDATE NOT FOR REPLICATION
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
				INNER JOIN deleted
				ON  inserted.[KeyID] = deleted.[KeyID] 
				CROSS APPLY (
							SELECT 'Address',		 CONVERT(varchar(MAX), deleted.[Address]), CONVERT(varchar(MAX), inserted.[Address])
									UNION ALL 		SELECT 'ApprovedBy',		 CONVERT(varchar(MAX), deleted.[ApprovedBy]), CONVERT(varchar(MAX), inserted.[ApprovedBy])
									UNION ALL 		SELECT 'City',		 CONVERT(varchar(MAX), deleted.[City]), CONVERT(varchar(MAX), inserted.[City])
									UNION ALL 		SELECT 'Contact',		 CONVERT(varchar(MAX), deleted.[Contact]), CONVERT(varchar(MAX), inserted.[Contact])
									UNION ALL 		SELECT 'Contract',		 CONVERT(varchar(MAX), deleted.[Contract]), CONVERT(varchar(MAX), inserted.[Contract])
									UNION ALL 		SELECT 'Country',		 CONVERT(varchar(MAX), deleted.[Country]), CONVERT(varchar(MAX), inserted.[Country])
									UNION ALL 		SELECT 'CustomerPO',		 CONVERT(varchar(MAX), deleted.[CustomerPO]), CONVERT(varchar(MAX), inserted.[CustomerPO])
									UNION ALL 		SELECT 'DateApproved',		 CONVERT(varchar(MAX), deleted.[DateApproved]), CONVERT(varchar(MAX), inserted.[DateApproved])
									UNION ALL 		SELECT 'Description',		 CONVERT(varchar(MAX), deleted.[Description]), CONVERT(varchar(MAX), inserted.[Description])
									UNION ALL 		SELECT 'FieldTicket',		 CONVERT(varchar(MAX), deleted.[FieldTicket]), CONVERT(varchar(MAX), inserted.[FieldTicket])
									UNION ALL 		SELECT 'JBBillMonth',		 CONVERT(varchar(MAX), deleted.[JBBillMonth]), CONVERT(varchar(MAX), inserted.[JBBillMonth])
									UNION ALL 		SELECT 'JBBillNumber',		 CONVERT(varchar(MAX), deleted.[JBBillNumber]), CONVERT(varchar(MAX), inserted.[JBBillNumber])
									UNION ALL 		SELECT 'JC Company',		 CONVERT(varchar(MAX), deleted.[JCCo]), CONVERT(varchar(MAX), inserted.[JCCo])
									UNION ALL 		SELECT 'OrderedBy',		 CONVERT(varchar(MAX), deleted.[OrderedBy]), CONVERT(varchar(MAX), inserted.[OrderedBy])
									UNION ALL 		SELECT 'OwnerJobNo',		 CONVERT(varchar(MAX), deleted.[OwnerJobNo]), CONVERT(varchar(MAX), inserted.[OwnerJobNo])
									UNION ALL 		SELECT 'Phone',		 CONVERT(varchar(MAX), deleted.[Phone]), CONVERT(varchar(MAX), inserted.[Phone])
									UNION ALL 		SELECT 'State',		 CONVERT(varchar(MAX), deleted.[State]), CONVERT(varchar(MAX), inserted.[State])
									UNION ALL 		SELECT 'Status',		 CONVERT(varchar(MAX), deleted.[Status]), CONVERT(varchar(MAX), inserted.[Status])
									UNION ALL 		SELECT 'Zip',		 CONVERT(varchar(MAX), deleted.[Zip]), CONVERT(varchar(MAX), inserted.[Zip])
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
			,'C'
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

	SELECT	@ErrorMessage ='Error ' + ISNULL(ERROR_MESSAGE(), '') + ' IN [dbo].[dbo.vtvJCFT_Audit_Update] trigger',
			@ErrorSeverity = ERROR_SEVERITY();

	RAISERROR(@ErrorMessage, @ErrorSeverity, 1);
END CATCH;
--------------------------------------------------------------------------------------
