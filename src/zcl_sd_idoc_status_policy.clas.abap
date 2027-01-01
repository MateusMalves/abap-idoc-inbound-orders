*&---------------------------------------------------------------------*
*& Class ZCL_SD_IDOC_STATUS_POLICY
*&---------------------------------------------------------------------*
*& Classifies an IDoc status (EDIDC-STATUS, history in EDIDS)
*& into the only question operations actually asks: what do
*& we do with this IDoc now - wait, reprocess, fix something
*& first, or stop touching it and call a human?
*&
*& This is the dead-letter-queue discipline applied to ALE:
*& a failed message is not one thing. Status 51 (application
*& document not posted) with a data error will fail again
*& identically until the data or the master data is fixed,
*& so blind reprocessing is a loop, not a recovery. Status
*& 64 (ready to be passed to application) is not an error
*& at all, it is a queue that has not drained. Status 68
*& means the system already decided no further processing
*& happens. Treating all three as "red IDoc, press BD87"
*& is how a monitoring screen becomes a second incident.
*&
*& The policy is pure: status + direction + attempt count
*& in, decision out. Attempt count comes from the status
*& history (how many error records EDIDS already holds),
*& and past the configured maximum a reprocessable IDoc
*& escalates to manual handling instead of retrying forever.
*&---------------------------------------------------------------------*
CLASS zcl_sd_idoc_status_policy DEFINITION
  PUBLIC
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.
    CONSTANTS co_category_done       TYPE string VALUE 'DONE'.
    CONSTANTS co_category_wait       TYPE string VALUE 'WAIT'.
    CONSTANTS co_category_reprocess  TYPE string VALUE 'REPROCESS'.
    CONSTANTS co_category_fix_first  TYPE string VALUE 'FIX_FIRST'.
    CONSTANTS co_category_manual     TYPE string VALUE 'MANUAL'.
    CONSTANTS co_category_unknown    TYPE string VALUE 'UNKNOWN'.

    CONSTANTS co_direction_outbound TYPE c LENGTH 1 VALUE '1'.
    CONSTANTS co_direction_inbound  TYPE c LENGTH 1 VALUE '2'.

    TYPES: BEGIN OF ty_decision,
             status        TYPE string,
             category      TYPE string,
             reprocessable TYPE abap_bool,
             escalate      TYPE abap_bool,
             action        TYPE string,
           END OF ty_decision.

    " One EDIDS status-history record, reduced to what the
    " attempt counter needs.
    TYPES: BEGIN OF ty_status_record,
             status TYPE string,
             logdat TYPE d,
             logtim TYPE t,
           END OF ty_status_record.
    TYPES ty_status_history TYPE STANDARD TABLE OF ty_status_record
      WITH EMPTY KEY.

    METHODS classify
      IMPORTING
        iv_status          TYPE string
        iv_direction       TYPE c
        iv_attempts        TYPE i DEFAULT 0
        iv_max_attempts    TYPE i DEFAULT 5
      RETURNING
        VALUE(rs_decision) TYPE ty_decision.

    " Attempts = error records already in the history for
    " this direction (51 inbound; 02/11/27 outbound). The
    " current status alone cannot tell a first failure from
    " the ninth identical one - EDIDS can.
    METHODS count_attempts
      IMPORTING
        it_history        TYPE ty_status_history
        iv_direction      TYPE c
      RETURNING
        VALUE(rv_attempts) TYPE i.

  PRIVATE SECTION.
    METHODS classify_inbound
      IMPORTING
        iv_status          TYPE string
      RETURNING
        VALUE(rs_decision) TYPE ty_decision.

    METHODS classify_outbound
      IMPORTING
        iv_status          TYPE string
      RETURNING
        VALUE(rs_decision) TYPE ty_decision.

    METHODS decision
      IMPORTING
        iv_status          TYPE string
        iv_category        TYPE string
        iv_action          TYPE string
      RETURNING
        VALUE(rs_decision) TYPE ty_decision.
ENDCLASS.


CLASS zcl_sd_idoc_status_policy IMPLEMENTATION.

  METHOD classify.
    IF iv_direction = co_direction_inbound.
      rs_decision = classify_inbound( iv_status ).
    ELSEIF iv_direction = co_direction_outbound.
      rs_decision = classify_outbound( iv_status ).
    ELSE.
      rs_decision = decision(
        iv_status   = iv_status
        iv_category = co_category_unknown
        iv_action   = |Direction '{ iv_direction }' is not 1 or 2: check EDIDC-DIRECT| ).
    ENDIF.

    " Retry budget. A reprocessable status that has already
    " burned its attempts is no longer a retry candidate:
    " whatever is wrong is not transient, and each further
    " automatic attempt only adds noise to EDIDS.
    IF rs_decision-reprocessable = abap_true
        AND iv_max_attempts > 0
        AND iv_attempts >= iv_max_attempts.
      rs_decision-category = co_category_manual.
      rs_decision-reprocessable = abap_false.
      rs_decision-escalate = abap_true.
      rs_decision-action =
        |{ iv_attempts } failed attempts reached the limit of { iv_max_attempts }: manual analysis, no more automatic reprocessing|.
    ENDIF.
  ENDMETHOD.

  METHOD classify_inbound.
    CASE iv_status.
      WHEN '53'.
        rs_decision = decision( iv_status = iv_status
          iv_category = co_category_done
          iv_action = 'Application document posted. Nothing to do.' ).
      WHEN '50' OR '62' OR '64'.
        " Added / passed / ready to be passed: the queue has
        " not drained yet (RBDAPP01 or the process code job).
        " Reprocessing here races the normal flow.
        rs_decision = decision( iv_status = iv_status
          iv_category = co_category_wait
          iv_action = 'Waiting for application posting (RBDAPP01). Not an error yet.' ).
      WHEN '51' OR '52'.
        " The application rejected it. Until the data, the
        " master data or the customizing changes, BD87 /
        " RBDMANI2 reproduces the same error - fix first,
        " then reprocess exactly once and read the result.
        rs_decision = decision( iv_status = iv_status
          iv_category = co_category_fix_first
          iv_action = 'Application error: read EDIDS status text, fix data/master data, then reprocess (BD87/RBDMANI2).' ).
      WHEN '56'.
        rs_decision = decision( iv_status = iv_status
          iv_category = co_category_fix_first
          iv_action = 'Partner profile error (WE20): fix the profile, then reprocess. Data is not the problem.' ).
      WHEN '60' OR '61'.
        rs_decision = decision( iv_status = iv_status
          iv_category = co_category_fix_first
          iv_action = 'Syntax/conversion error in the IDoc itself: partner mapping or segment version, fix at the sender/mapping.' ).
      WHEN '63' OR '65' OR '66'.
        rs_decision = decision( iv_status = iv_status
          iv_category = co_category_wait
          iv_action = 'Passing/predecessor pending: check the queue and predecessor IDocs before touching this one.' ).
      WHEN '68' OR '69' OR '70'.
        rs_decision = decision( iv_status = iv_status
          iv_category = co_category_manual
          iv_action = 'No further processing / edited IDoc: manual decision, the system will not retry this.' ).
      WHEN OTHERS.
        rs_decision = decision( iv_status = iv_status
          iv_category = co_category_unknown
          iv_action = |Inbound status { iv_status } not classified here: check WE02/WE05 and the status text before acting.| ).
    ENDCASE.
  ENDMETHOD.

  METHOD classify_outbound.
    CASE iv_status.
      WHEN '03' OR '12' OR '18' OR '22'.
        rs_decision = decision( iv_status = iv_status
          iv_category = co_category_done
          iv_action = 'Passed to port / dispatch OK. Delivery confirmation is the partner acknowledgement, not this status.' ).
      WHEN '30'.
        rs_decision = decision( iv_status = iv_status
          iv_category = co_category_wait
          iv_action = 'Ready for dispatch (ALE): waiting for RSEOUT00 or the dispatch job.' ).
      WHEN '02' OR '11' OR '27'.
        " Port/dispatch failures are the genuinely transient
        " class outbound: subsystem down, RFC destination
        " unreachable. Retry is meaningful once the channel
        " is back - and only then.
        rs_decision = decision( iv_status = iv_status
          iv_category = co_category_reprocess
          iv_action = 'Dispatch/port error: verify RFC destination/port health, then reprocess (BD87/RSEOUT00).' ).
      WHEN '01' OR '04' OR '05' OR '07' OR '26' OR '29' OR '34' OR '36'.
        rs_decision = decision( iv_status = iv_status
          iv_category = co_category_fix_first
          iv_action = 'Error before dispatch (syntax, conversion, control record): fix mapping/customizing, reprocessing alone changes nothing.' ).
      WHEN '31' OR '32' OR '33'.
        rs_decision = decision( iv_status = iv_status
          iv_category = co_category_manual
          iv_action = 'No further processing / edited IDoc: manual decision.' ).
      WHEN OTHERS.
        rs_decision = decision( iv_status = iv_status
          iv_category = co_category_unknown
          iv_action = |Outbound status { iv_status } not classified here: check WE02/WE05 and the status text before acting.| ).
    ENDCASE.
  ENDMETHOD.

  METHOD count_attempts.
    LOOP AT it_history INTO DATA(ls_record).
      IF iv_direction = co_direction_inbound.
        IF ls_record-status = '51' OR ls_record-status = '52'.
          rv_attempts = rv_attempts + 1.
        ENDIF.
      ELSE.
        IF ls_record-status = '02' OR ls_record-status = '11'
            OR ls_record-status = '27'.
          rv_attempts = rv_attempts + 1.
        ENDIF.
      ENDIF.
    ENDLOOP.
  ENDMETHOD.

  METHOD decision.
    rs_decision-status = iv_status.
    rs_decision-category = iv_category.
    rs_decision-action = iv_action.
    " Only the transient class is reprocessable as-is.
    " FIX_FIRST becomes reprocessable after the fix, which
    " is a human statement, not something this policy can
    " assert from the status alone.
    rs_decision-reprocessable =
      xsdbool( iv_category = co_category_reprocess ).
  ENDMETHOD.
ENDCLASS.
