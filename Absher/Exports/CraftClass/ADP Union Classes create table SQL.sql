    DECLARE   @RowCount      BIGINT          = 0;

    DECLARE   @logdate       DATETIME        = NULL
            , @logsource     VARCHAR(8000)   = NULL
            , @logmessage    VARCHAR(8000)   = NULL
            , @SQL           NVARCHAR(MAX)   = N''
            , @VPUserName    VARCHAR(100)    = SUSER_SNAME();

    SELECT @SQL = N'
    IF OBJECT_ID(''dbo.budADPUnionClasses'', ''U'') IS NULL

    CREATE TABLE Viewpoint.dbo.budADPUnionClasses
		( PRCo              dbo.bCompany            NOT NULL
        , Craft			    dbo.bCraft              NOT NULL
		, Class             dbo.bClass              NOT NULL
		, ADPUnion          VARCHAR(15)             NULL
        , ADPClass          VARCHAR(15)             NULL
        , ActiveYN		    CHAR(1)                 NOT NULL DEFAULT (''N'')
        , UniqueAttchID     UNIQUEIDENTIFIER        NULL
        , KeyID             BIGINT IDENTITY(1,1)    NOT NULL);

    IF OBJECT_ID(''dbo.udADPUnionClasses'', ''V'') IS NULL
        EXEC(''CREATE VIEW dbo.udADPUnionClasses AS SELECT a.* FROM dbo.budADPUnionClasses a'');';

    EXEC Viewpoint.sys.sp_executesql @SQL;

-- vDDFHc
;WITH CTE AS
(
    SELECT *
    FROM
    (
        VALUES
        ('udADPUnionClasses', 'ADP Union Classes', '1', 'Y', NULL, 'udADPUnionClasses', NULL, NULL, 'UD', 'frmUDUserGeneratedForm', NULL, NULL, NULL, NULL, NULL, 'Y', NULL, 'UD', NULL, NULL, NULL, 'udADPUnionClasses', 'N')
    ) A
    (
          Form, Title, FormType, ShowOnMenu, IconKey, ViewName, JoinClause, WhereClause
        , AssemblyName, FormClassName, ProgressClip, FormNumber, NotesTab, LoadProc
        , PostedTable, AllowAttachments, Version, Mod, CoColumn, OrderByClause
        , DefaultTabPage, SecurityForm, DetailFormSecurity
    )
)
MERGE Viewpoint.dbo.vDDFHc AS T
USING CTE AS S
    ON T.Form = S.Form
WHEN MATCHED THEN
    UPDATE SET
          T.Title              = S.Title
        , T.FormType           = S.FormType
        , T.ShowOnMenu         = S.ShowOnMenu
        , T.IconKey            = S.IconKey
        , T.ViewName           = S.ViewName
        , T.JoinClause         = S.JoinClause
        , T.WhereClause        = S.WhereClause
        , T.AssemblyName       = S.AssemblyName
        , T.FormClassName      = S.FormClassName
        , T.ProgressClip       = S.ProgressClip
        , T.FormNumber         = S.FormNumber
        , T.NotesTab           = S.NotesTab
        , T.LoadProc           = S.LoadProc
        , T.PostedTable        = S.PostedTable
        , T.AllowAttachments   = S.AllowAttachments
        , T.Version            = S.Version
        , T.Mod                = S.Mod
        , T.CoColumn           = S.CoColumn
        , T.OrderByClause      = S.OrderByClause
        , T.DefaultTabPage     = S.DefaultTabPage
        , T.SecurityForm       = S.SecurityForm
        , T.DetailFormSecurity = S.DetailFormSecurity
WHEN NOT MATCHED BY TARGET THEN
    INSERT
    (
          Form, Title, FormType, ShowOnMenu, IconKey, ViewName, JoinClause, WhereClause
        , AssemblyName, FormClassName, ProgressClip, FormNumber, NotesTab, LoadProc
        , PostedTable, AllowAttachments, Version, Mod, CoColumn, OrderByClause
        , DefaultTabPage, SecurityForm, DetailFormSecurity
    )
    VALUES
    (
          S.Form, S.Title, S.FormType, S.ShowOnMenu, S.IconKey, S.ViewName, S.JoinClause, S.WhereClause
        , S.AssemblyName, S.FormClassName, S.ProgressClip, S.FormNumber, S.NotesTab, S.LoadProc
        , S.PostedTable, S.AllowAttachments, S.Version, S.Mod, S.CoColumn, S.OrderByClause
        , S.DefaultTabPage, S.SecurityForm, S.DetailFormSecurity
    );

-- vDDFIc
;WITH CTE AS
(
    SELECT *
    FROM
    (
        VALUES    ('udADPUnionClasses', '5000', 'udADPUnionClasses', 'PRCo', 'PRCo', 'bPRCo', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '0', NULL, 'Y', NULL, NULL, NULL, NULL, '6', NULL, '2', '0', NULL, 'N', 'PRCo', 'Y', 'Y', NULL, '0', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, 'N', 'N', 'N', NULL, NULL, '0', NULL, NULL)
                , ('udADPUnionClasses', '5005', 'udADPUnionClasses', 'Craft', 'Craft', 'bCraft', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '0', NULL, 'Y', NULL, NULL, NULL, NULL, '6', NULL, '2', '0', NULL, 'N', 'Craft', 'Y', 'Y', NULL, '0', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, 'N', 'N', 'N', NULL, NULL, '0', NULL, NULL)
                , ('udADPUnionClasses', '5010', 'udADPUnionClasses', 'Class', 'Class', 'bClass', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '0', NULL, 'Y', NULL, NULL, NULL, NULL, '6', NULL, '2', '0', NULL, 'N', 'Class', 'Y', 'Y', NULL, '0', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, 'N', 'N', 'N', NULL, NULL, '0', NULL, NULL)
                , ('udADPUnionClasses', '5015', 'udADPUnionClasses', 'ADPUnion', 'ADP Union', NULL, '0', NULL, '15', NULL, NULL, NULL, NULL, NULL, NULL, NULL, '1', NULL, 'N', NULL, NULL, NULL, NULL, '6', NULL, '4', '0', NULL, 'N', 'ADP Union', 'Y', 'Y', NULL, '0', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, 'N', 'N', 'N', NULL, NULL, '0', NULL, NULL)
                , ('udADPUnionClasses', '5020', 'udADPUnionClasses', 'ADPClass', 'ADP Class', NULL, '0', NULL, '15', NULL, NULL, NULL, NULL, NULL, NULL, NULL, '1', NULL, 'N', NULL, NULL, NULL, NULL, '6', NULL, '4', '0', NULL, 'N', 'ADP Class', 'Y', 'Y', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, 'N', 'N', 'N', NULL, NULL, '0', NULL, NULL)
                , ('udADPUnionClasses', '5025', 'udADPUnionClasses', 'ActiveYN', 'Active', 'bYN', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '1', NULL, 'Y', NULL, NULL, NULL, NULL, '6', NULL, '4', '0', NULL, 'N', 'Active', 'Y', 'Y', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, 'N', 'N', 'N', NULL, NULL, '0', NULL, NULL)
    ) A
    (
          Form, Seq, ViewName, ColumnName, Description, Datatype, InputType, InputMask, InputLength, Prec
        , ActiveLookup, LookupParams, LookupLoadSeq, SetupForm, SetupParams, StatusText, Tab, TabIndex, Req, ValProc
        , ValParams, ValLevel, UpdateGroup, ControlType, ControlPosition, FieldType, DefaultType, DefaultValue, InputSkip, Label
        , ShowGrid, ShowForm, GridCol, AutoSeqType, MinValue, MaxValue, ValExpression, ValExpError, ComboType, GridColHeading
        , HeaderLinkSeq, CustomControlSize, Computed, ShowDesc, ColWidth, DescriptionColWidth, IsFormFilter, ExcludeFromAggregation, MaskText, DisableInput
        , ShowInSearchLabel, OverrideStdDefaultYN, LoadOnDemand, MappedColumnNameToSource, TimeStampNotesYN
    )
)
MERGE Viewpoint.dbo.vDDFIc AS T
USING CTE AS S
    ON  T.Form = S.Form
    AND T.Seq  = S.Seq
WHEN MATCHED THEN
    UPDATE SET
          T.ViewName                 = S.ViewName
        , T.ColumnName               = S.ColumnName
        , T.Description              = S.Description
        , T.Datatype                 = S.Datatype
        , T.InputType                = S.InputType
        , T.InputMask                = S.InputMask
        , T.InputLength              = S.InputLength
        , T.Prec                     = S.Prec
        , T.Tab                      = S.Tab
        , T.Req                      = S.Req
        , T.ControlType              = S.ControlType
        , T.FieldType                = S.FieldType
        , T.DefaultType              = S.DefaultType
        , T.InputSkip                = S.InputSkip
        , T.Label                    = S.Label
        , T.ShowGrid                 = S.ShowGrid
        , T.ShowForm                 = S.ShowForm
        , T.AutoSeqType              = S.AutoSeqType
        , T.IsFormFilter             = S.IsFormFilter
        , T.ExcludeFromAggregation   = S.ExcludeFromAggregation
        , T.MaskText                 = S.MaskText
        , T.ShowInSearchLabel        = S.ShowInSearchLabel
        , T.OverrideStdDefaultYN     = S.OverrideStdDefaultYN
        , T.LoadOnDemand             = S.LoadOnDemand
        , T.TimeStampNotesYN         = S.TimeStampNotesYN
WHEN NOT MATCHED BY TARGET THEN
    INSERT
    (
          Form, Seq, ViewName, ColumnName, Description, Datatype, InputType, InputMask, InputLength, Prec
        , ActiveLookup, LookupParams, LookupLoadSeq, SetupForm, SetupParams, StatusText, Tab, TabIndex, Req, ValProc
        , ValParams, ValLevel, UpdateGroup, ControlType, ControlPosition, FieldType, DefaultType, DefaultValue, InputSkip, Label
        , ShowGrid, ShowForm, GridCol, AutoSeqType, MinValue, MaxValue, ValExpression, ValExpError, ComboType, GridColHeading
        , HeaderLinkSeq, CustomControlSize, Computed, ShowDesc, ColWidth, DescriptionColWidth, IsFormFilter, ExcludeFromAggregation, MaskText, DisableInput
        , ShowInSearchLabel, OverrideStdDefaultYN, LoadOnDemand, MappedColumnNameToSource, TimeStampNotesYN
    )
    VALUES
    (
          S.Form, S.Seq, S.ViewName, S.ColumnName, S.Description, S.Datatype, S.InputType, S.InputMask, S.InputLength, S.Prec
        , S.ActiveLookup, S.LookupParams, S.LookupLoadSeq, S.SetupForm, S.SetupParams, S.StatusText, S.Tab, S.TabIndex, S.Req, S.ValProc
        , S.ValParams, S.ValLevel, S.UpdateGroup, S.ControlType, S.ControlPosition, S.FieldType, S.DefaultType, S.DefaultValue, S.InputSkip, S.Label
        , S.ShowGrid, S.ShowForm, S.GridCol, S.AutoSeqType, S.MinValue, S.MaxValue, S.ValExpression, S.ValExpError, S.ComboType, S.GridColHeading
        , S.HeaderLinkSeq, S.CustomControlSize, S.Computed, S.ShowDesc, S.ColWidth, S.DescriptionColWidth, S.IsFormFilter, S.ExcludeFromAggregation, S.MaskText, S.DisableInput
        , S.ShowInSearchLabel, S.OverrideStdDefaultYN, S.LoadOnDemand, S.MappedColumnNameToSource, S.TimeStampNotesYN
    );

-- vDDFTc
;WITH CTE AS
(
    SELECT *
    FROM
    (
        VALUES
              ('udADPUnionClasses', '0', 'Grid', NULL, '1', NULL, '0', NULL)
            , ('udADPUnionClasses', '1', 'Info', NULL, '0', NULL, '0', NULL)
    ) A (Form, Tab, Title, GridForm, LoadSeq, IsVisible, Type, QueryName)
)
MERGE Viewpoint.dbo.vDDFTc AS T
USING CTE AS S
    ON  T.Form = S.Form
    AND T.Tab  = S.Tab
WHEN MATCHED THEN
    UPDATE SET
          T.Title     = S.Title
        , T.GridForm  = S.GridForm
        , T.LoadSeq   = S.LoadSeq
        , T.IsVisible = S.IsVisible
        , T.Type      = S.Type
        , T.QueryName = S.QueryName
WHEN NOT MATCHED BY TARGET THEN
    INSERT
        (Form, Tab, Title, GridForm, LoadSeq, IsVisible, Type, QueryName)
    VALUES
        (S.Form, S.Tab, S.Title, S.GridForm, S.LoadSeq, S.IsVisible, S.Type, S.QueryName);

-- vDDMFc
    ALTER TABLE Viewpoint.dbo.vDDMFc DISABLE TRIGGER ALL;

    ;WITH CTE AS
    (
        SELECT *
        FROM
        (
            VALUES    ('UD', 'udADPUnionClasses', 'Y')
                    , ('PR', 'udADPUnionClasses', 'Y')
        ) A (Mod, Form, Active)
    )
    MERGE Viewpoint.dbo.vDDMFc AS T
    USING CTE AS S
        ON  T.Mod  = S.Mod
        AND T.Form = S.Form
    WHEN MATCHED THEN
        UPDATE SET T.Active = S.Active
    WHEN NOT MATCHED BY TARGET THEN
        INSERT (Mod, Form, Active)
        VALUES (S.Mod, S.Form, S.Active);

    ALTER TABLE Viewpoint.dbo.vDDMFc ENABLE TRIGGER ALL;

-- bUDTH
;WITH CTE AS
(
    SELECT *
    FROM
    (
        VALUES
        ('udADPUnionClasses', 'ADP Union Classes', 'udADPUnionClasses', 'N', 'itbizapps@absherco.com', GETDATE(), NULL, NULL, 'Y', 'N', '0', 'Y', 'N')
    ) A
    (
          TableName, Description, FormName, CompanyBasedYN, CreatedBy, DateCreated
        , LastRunDate, Notes, Created, Dirty, UseNotesTab, AuditTable, EnableFieldView
    )
)
MERGE Viewpoint.dbo.bUDTH AS T
USING CTE AS S
    ON T.TableName = S.TableName
WHEN MATCHED THEN
    UPDATE SET
          T.Description     = S.Description
        , T.FormName        = S.FormName
        , T.CompanyBasedYN  = S.CompanyBasedYN
        , T.LastRunDate     = S.LastRunDate
        , T.Notes           = S.Notes
        , T.Created         = S.Created
        , T.Dirty           = S.Dirty
        , T.UseNotesTab     = S.UseNotesTab
        , T.AuditTable      = S.AuditTable
        , T.EnableFieldView = S.EnableFieldView
WHEN NOT MATCHED BY TARGET THEN
    INSERT
    (
          TableName, Description, FormName, CompanyBasedYN, CreatedBy, DateCreated
        , LastRunDate, Notes, Created, Dirty, UseNotesTab, AuditTable, EnableFieldView
    )
    VALUES
    (
          S.TableName, S.Description, S.FormName, S.CompanyBasedYN, S.CreatedBy, S.DateCreated
        , S.LastRunDate, S.Notes, S.Created, S.Dirty, S.UseNotesTab, S.AuditTable, S.EnableFieldView
    );

-- bUDTC
;WITH CTE AS
(
    SELECT *
    FROM
    (
        VALUES    ('udADPUnionClasses', 'PRCo', 'PRCo', '0', 'bPRCo', NULL, NULL, NULL, NULL, NULL, '6', NULL, NULL, NULL, NULL,                            '5000', '0', NULL)
                , ('udADPUnionClasses', 'Craft', 'Craft', '1', 'bCraft', NULL, NULL, NULL, NULL, NULL, '6', NULL, NULL, NULL, NULL,                         '5005', '0', NULL)
                , ('udADPUnionClasses', 'Class', 'Class', '2', 'bClass', NULL, NULL, NULL, NULL, NULL, '6', NULL, NULL, NULL, NULL,                         '5010', '0', NULL)
                , ('udADPUnionClasses', 'ADPUnion', 'ADP Union', NULL, NULL, '0', NULL, '15', NULL, NULL, '6', NULL, NULL, NULL, NULL,                      '5015', '0', NULL)
                , ('udADPUnionClasses', 'ADPClass', 'ADP Class', NULL, NULL, '0', NULL, '15', NULL, NULL, '6', NULL, NULL, NULL, NULL,                      '5020', NULL, NULL)
                , ('udADPUnionClasses', 'ActiveYN', 'Active', NULL, 'bYN', NULL, NULL, NULL, NULL, NULL, '6', NULL, NULL, NULL, NULL,                       '5025', NULL, NULL)
    ) A
    (
          TableName, ColumnName, Description, KeySeq, DataType, InputType, InputMask, InputLength
        , Prec, FormSeq, ControlType, OptionButtons, StatusText, Tab, Notes, DDFISeq
        , AutoSeqType, ComboType
    )
)
MERGE Viewpoint.dbo.bUDTC AS T
USING CTE AS S
    ON  T.TableName  = S.TableName
    AND T.ColumnName = S.ColumnName
WHEN MATCHED THEN
    UPDATE SET
          T.Description   = S.Description
        , T.KeySeq        = S.KeySeq
        , T.DataType      = S.DataType
        , T.InputType     = S.InputType
        , T.InputMask     = S.InputMask
        , T.InputLength   = S.InputLength
        , T.Prec          = S.Prec
        , T.FormSeq       = S.FormSeq
        , T.ControlType   = S.ControlType
        , T.OptionButtons = S.OptionButtons
        , T.StatusText    = S.StatusText
        , T.Tab           = S.Tab
        , T.Notes         = S.Notes
        , T.DDFISeq       = S.DDFISeq
        , T.AutoSeqType   = S.AutoSeqType
        , T.ComboType     = S.ComboType
WHEN NOT MATCHED BY TARGET THEN
    INSERT
    (
          TableName, ColumnName, Description, KeySeq, DataType, InputType, InputMask, InputLength
        , Prec, FormSeq, ControlType, OptionButtons, StatusText, Tab, Notes, DDFISeq
        , AutoSeqType, ComboType
    )
    VALUES
    (
          S.TableName, S.ColumnName, S.Description, S.KeySeq, S.DataType, S.InputType, S.InputMask, S.InputLength
        , S.Prec, S.FormSeq, S.ControlType, S.OptionButtons, S.StatusText, S.Tab, S.Notes, S.DDFISeq
        , S.AutoSeqType, S.ComboType
    );

/*
INSERT INTO budADPUnionClasses
	(PRCo, Craft, Class, ADPUnion, ADPClass, ActiveYN)

SELECT DISTINCT
	  PRCo			= PRCC.PRCo
	, Craft			= PRCC.Craft
	, Class			= PRCC.Class
	, ADPUnion		= OLD.ADPUnion
	, ADPClass		= OLD.ADPClass
	, ActiveYN		= CASE WHEN ISNULL(PRCC.Description,'') LIKE '%DO%NOT%' THEN 'N' ELSE 'Y' END
FROM bPRCC PRCC
	JOIN bPRCM PRCM
		ON	PRCC.PRCo	= PRCM.PRCo
		AND PRCC.Craft	= PRCM.Craft
	JOIN bPRCO PRCO
		ON	PRCC.PRCo	= PRCO.PRCo
		AND PRCO.udADPYN	= 'Y'
	LEFT JOIN oldbudADPUnionClasses20260818 OLD
		ON	PRCC.PRCo		= OLD.PRCo
		AND PRCC.Craft		= OLD.Craft
		AND PRCC.Class		= OLD.Class
	LEFT JOIN dbo.budADPUnionClasses C
		ON	PRCC.PRCo		= C.PRCo
		AND PRCC.Craft		= C.Craft
		AND PRCC.Class		= C.Class
--ORDER BY PRCC.Description
*/