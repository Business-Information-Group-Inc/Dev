
/***************************************/
CREATE TRIGGER [dbo].[vJCFTd] ON [dbo].[vJCFT] for DELETE as
/*-----------------------------------------------------------------
* Created By:	ECV 04/29/20
* Modified By:
*
*
*----------------------------------------------------------------*/
declare @errmsg varchar(255), @numrows int
    
select @numrows = @@rowcount
if @numrows = 0 return

set nocount on
  
---- Check bJCJP for detail
IF EXISTS(SELECT TOP 1 1 FROM DELETED D WHERE NOT D.[Status] = 'O')
	BEGIN
	SELECT @errmsg = 'Status is not Open'
	GOTO ERROR
	END	
   
RETURN
   
ERROR:
   	SELECT @errmsg = isnull(@errmsg,'') + ' - cannot delete vJCFT!'
   	RAISERROR(@errmsg, 11, -1);
   	ROLLBACK TRANSACTION

   
   
   
  
 







