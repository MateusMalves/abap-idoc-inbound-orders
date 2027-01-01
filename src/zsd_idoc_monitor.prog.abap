*&---------------------------------------------------------------------*
*& Report ZSD_IDOC_MONITOR
*&---------------------------------------------------------------------*
*& IDoc monitor with a decision attached: reads EDIDC for a
*& message type/direction, counts failed attempts in EDIDS
*& per IDoc, and prints the ZCL_SD_IDOC_STATUS_POLICY
*& classification next to each row. WE02/WE05 show status;
*& this shows what to do about it, which is the question
*& operations asks at 3 a.m.
*&
*& Read-only by design. Reprocessing itself stays where SAP
*& puts it - BD87 (mass), RBDMANI2 (inbound error status),
*& RBDAPP01 (status 64), RSEOUT00 (outbound dispatch) -
*& because those tools write the status records and respect
*& partner-profile locking. A monitor that also reprocesses
*& is how an IDoc gets posted twice from two screens.
*&
*& Attempt counting is set-based: one SELECT over EDIDS for
*& all listed IDocs, aggregated in memory. No SELECT inside
*& the display LOOP.
*&---------------------------------------------------------------------*
REPORT zsd_idoc_monitor.

DATA gv_status TYPE c LENGTH 2.
DATA gv_credat TYPE d.

PARAMETERS p_mestyp TYPE c LENGTH 30 DEFAULT 'ORDERS'.
PARAMETERS p_direct TYPE c LENGTH 1 DEFAULT '2'.
PARAMETERS p_maxatt TYPE i DEFAULT 5.
PARAMETERS p_limit TYPE i DEFAULT 200.

SELECT-OPTIONS s_status FOR gv_status.
SELECT-OPTIONS s_credat FOR gv_credat.

AT SELECTION-SCREEN.
  IF p_direct <> '1' AND p_direct <> '2'.
    MESSAGE 'Direction must be 1 (outbound) or 2 (inbound)' TYPE 'E'.
  ENDIF.
  IF p_limit <= 0 OR p_limit > 1000.
    MESSAGE 'Limit must be between 1 and 1000' TYPE 'E'.
  ENDIF.
  IF p_maxatt <= 0.
    MESSAGE 'Max attempts must be positive' TYPE 'E'.
  ENDIF.

START-OF-SELECTION.
  DATA(lv_mestyp) = condense( p_mestyp ).

  SELECT docnum, status, direct, mestyp, idoctp,
         sndprn, rcvprn, credat, cretim
    FROM edidc
    WHERE mestyp = @lv_mestyp
      AND direct = @p_direct
      AND status IN @s_status
      AND credat IN @s_credat
    ORDER BY credat DESCENDING, cretim DESCENDING
    INTO TABLE @DATA(lt_idocs)
    UP TO @p_limit ROWS.

  IF lt_idocs IS INITIAL.
    WRITE: / 'No IDocs found for the selection.'.
    RETURN.
  ENDIF.

  " Status history for exactly the listed IDocs, one query.
  DATA lt_docnums TYPE STANDARD TABLE OF string WITH EMPTY KEY.
  LOOP AT lt_idocs INTO DATA(ls_idoc).
    APPEND ls_idoc-docnum TO lt_docnums.
  ENDLOOP.

  SELECT docnum, status, logdat, logtim
    FROM edids
    FOR ALL ENTRIES IN @lt_idocs
    WHERE docnum = @lt_idocs-docnum
    INTO TABLE @DATA(lt_history).

  DATA(lo_policy) = NEW zcl_sd_idoc_status_policy( ).

  WRITE: / 'IDoc', 18 'Status', 26 'Category', 40 'Attempts',
           50 'Partner', 72 'Action'.
  ULINE.

  LOOP AT lt_idocs INTO ls_idoc.
    DATA lt_own_history TYPE zcl_sd_idoc_status_policy=>ty_status_history.
    CLEAR lt_own_history.
    LOOP AT lt_history INTO DATA(ls_hist)
        WHERE docnum = ls_idoc-docnum.
      APPEND VALUE #( status = ls_hist-status
                      logdat = ls_hist-logdat
                      logtim = ls_hist-logtim )
        TO lt_own_history.
    ENDLOOP.

    DATA(lv_attempts) = lo_policy->count_attempts(
      it_history   = lt_own_history
      iv_direction = p_direct ).
    DATA(ls_decision) = lo_policy->classify(
      iv_status       = ls_idoc-status
      iv_direction    = p_direct
      iv_attempts     = lv_attempts
      iv_max_attempts = p_maxatt ).

    DATA(lv_partner) = COND string(
      WHEN p_direct = '2' THEN ls_idoc-sndprn
      ELSE ls_idoc-rcvprn ).

    WRITE: / ls_idoc-docnum,
             18 ls_idoc-status,
             26 ls_decision-category,
             40 lv_attempts,
             50 lv_partner,
             72 ls_decision-action.
  ENDLOOP.

  SKIP.
  WRITE: / 'Read-only monitor: reprocess via BD87 / RBDMANI2 /',
           'RBDAPP01 / RSEOUT00 after fixing the cause.'.
