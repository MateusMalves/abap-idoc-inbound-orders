*&---------------------------------------------------------------------*
*& Class ZCL_SD_IDOC_INBOUND_HANDLER
*&---------------------------------------------------------------------*
*& Orchestrates one inbound ORDERS IDoc: parse, validate,
*& check idempotency, create, and decide the IDoc status
*& the process-code function module must write back (53
*& posted, 51 application error). It returns that decision
*& plus the status-record messages; writing EDIDS itself is
*& the inbound FM's job in a real system (IDOC_STATUS table
*& of the process code), which is exactly why the decision
*& is a value here and not a side effect.
*&
*& The rule that shapes everything: reprocessing is normal.
*& BD87, RBDMANI2 and partner re-sends all deliver the same
*& IDoc again, so this handler must be safe to run twice.
*& That is why a missing external reference (the customer
*& PO number) is an error here even though the parser only
*& warns: without an idempotency key, the second run cannot
*& tell a re-send from a new order, and creating blindly is
*& how one PO becomes two deliveries.
*&
*& Fail-closed order of operations: parse errors stop before
*& the store is even asked; the store is asked before the
*& creator is called; the creator is called at most once
*& per IDoc, and only for content never seen before.
*&---------------------------------------------------------------------*
CLASS zcl_sd_idoc_inbound_handler DEFINITION
  PUBLIC
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.
    CONSTANTS co_status_posted TYPE string VALUE '53'.
    CONSTANTS co_status_error  TYPE string VALUE '51'.

    TYPES ty_messages TYPE STANDARD TABLE OF string
      WITH EMPTY KEY.

    TYPES: BEGIN OF ty_result,
             idoc_status  TYPE string,
             order_number TYPE string,
             duplicate    TYPE abap_bool,
             fingerprint  TYPE string,
             findings     TYPE zcl_sd_idoc_orders_parser=>ty_findings,
             messages     TYPE ty_messages,
           END OF ty_result.

    METHODS constructor
      IMPORTING
        io_store   TYPE REF TO zif_sd_idoc_order_store
        io_creator TYPE REF TO zif_sd_idoc_order_creator.

    METHODS process
      IMPORTING
        is_control       TYPE zcl_sd_idoc_orders_parser=>ty_control
        it_segments      TYPE zcl_sd_idoc_orders_parser=>ty_segments
      RETURNING
        VALUE(rs_result) TYPE ty_result.

  PRIVATE SECTION.
    DATA mo_store   TYPE REF TO zif_sd_idoc_order_store.
    DATA mo_creator TYPE REF TO zif_sd_idoc_order_creator.
    DATA mo_parser  TYPE REF TO zcl_sd_idoc_orders_parser.
ENDCLASS.


CLASS zcl_sd_idoc_inbound_handler IMPLEMENTATION.

  METHOD constructor.
    mo_store = io_store.
    mo_creator = io_creator.
    mo_parser = NEW #( ).
  ENDMETHOD.

  METHOD process.
    DATA(ls_parsed) = mo_parser->parse(
      is_control  = is_control
      it_segments = it_segments ).
    rs_result-findings = ls_parsed-findings.
    rs_result-fingerprint = ls_parsed-fingerprint.
    rs_result-idoc_status = co_status_error.

    IF ls_parsed-is_valid = abap_false.
      LOOP AT ls_parsed-findings INTO DATA(ls_finding)
          WHERE severity = zcl_sd_idoc_orders_parser=>co_severity_error.
        APPEND |{ ls_finding-code }: { ls_finding-message }|
          TO rs_result-messages.
      ENDLOOP.
      RETURN.
    ENDIF.

    " Warnings travel into the status text: a posted IDoc
    " with an ignored unknown segment should say so in
    " EDIDS, not only in a log nobody opens.
    LOOP AT ls_parsed-findings INTO ls_finding
        WHERE severity = zcl_sd_idoc_orders_parser=>co_severity_warning.
      APPEND |Warning { ls_finding-code }: { ls_finding-message }|
        TO rs_result-messages.
    ENDLOOP.

    IF ls_parsed-order-external_ref IS INITIAL.
      APPEND 'EXTERNAL_REF_MISSING: no customer PO number, ' &&
             'idempotency cannot be guaranteed, not posting'
        TO rs_result-messages.
      RETURN.
    ENDIF.

    DATA(ls_existing) = mo_store->find_existing(
      iv_partner      = ls_parsed-order-sold_to
      iv_external_ref = ls_parsed-order-external_ref
      iv_fingerprint  = ls_parsed-fingerprint ).

    CASE ls_existing-state.
      WHEN zif_sd_idoc_order_store=>co_same
        OR zif_sd_idoc_order_store=>co_unknown.
        " Re-send of content already posted (or an existing
        " order we cannot compare): success without creating.
        " Status 53 is honest here - the application document
        " for this IDoc exists; it just was not created twice.
        rs_result-idoc_status = co_status_posted.
        rs_result-duplicate = abap_true.
        rs_result-order_number = ls_existing-order_number.
        APPEND |Duplicate of order { ls_existing-order_number } | &&
               |({ ls_existing-state }), nothing created|
          TO rs_result-messages.
        RETURN.

      WHEN zif_sd_idoc_order_store=>co_different.
        APPEND |External reference { ls_parsed-order-external_ref } | &&
               |already exists as order { ls_existing-order_number } | &&
               |with different content: manual decision required|
          TO rs_result-messages.
        RETURN.

      WHEN zif_sd_idoc_order_store=>co_not_found.
        " Fall through to creation below.

      WHEN OTHERS.
        APPEND |Store returned unknown state '{ ls_existing-state }', not posting|
          TO rs_result-messages.
        RETURN.
    ENDCASE.

    DATA(ls_created) = mo_creator->create_order( ls_parsed-order ).
    APPEND LINES OF ls_created-messages TO rs_result-messages.

    IF ls_created-success = abap_true
        AND ls_created-order_number IS NOT INITIAL.
      rs_result-idoc_status = co_status_posted.
      rs_result-order_number = ls_created-order_number.
      APPEND |Sales order { ls_created-order_number } created|
        TO rs_result-messages.
    ELSE.
      " Creator failure (or success without a document
      " number, which is not success) leaves status 51:
      " the IDoc stays reprocessable after the cause is
      " fixed, per ZCL_SD_IDOC_STATUS_POLICY.
      APPEND 'Order creation failed, IDoc remains in error for reprocessing after fix'
        TO rs_result-messages.
    ENDIF.
  ENDMETHOD.
ENDCLASS.
