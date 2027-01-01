*&---------------------------------------------------------------------*
*& Class ZCL_SD_IDOC_BAPI_CREATOR
*&---------------------------------------------------------------------*
*& Real creator: maps the validated snapshot to
*& BAPI_SALESORDER_CREATEFROMDAT2 and interprets BAPIRET2.
*& This is the only class that would create anything in a
*& real system, and it follows the BAPI rung's discipline:
*& the return table decides, never sy-subrc; commit only on
*& a clean return with a document number; rollback on any
*& error so a half-created order cannot survive.
*&
*& Conversion duties an IDoc brings with it, handled or
*& stated here instead of discovered in production:
*&  - Partner/material numbers arrive in external format;
*&    ALPHA conversion exit is applied before the BAPI.
*&  - E1EDP01-MENEE is the ISO unit code; it is translated
*&    through T006-ISOCODE to the SAP unit, falling back to
*&    the raw value (and a message) when unknown.
*&  - E1EDK01-CURCY is ISO currency and is NOT passed to
*&    the BAPI here: order currency determination from the
*&    customer is the standard path, and forcing it needs
*&    the TCURC ISO conversion plus a business decision.
*&  - Document type: E1EDK01-BSART is the customer's PO
*&    type, not the SD order type. AUART is configuration
*&    (constructor, default OR), never copied from BSART.
*&---------------------------------------------------------------------*
CLASS zcl_sd_idoc_bapi_creator DEFINITION
  PUBLIC
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.
    INTERFACES zif_sd_idoc_order_creator.

    METHODS constructor
      IMPORTING
        iv_doc_type  TYPE string DEFAULT 'OR'
        iv_lead_days TYPE i DEFAULT 7.

  PRIVATE SECTION.
    DATA mv_doc_type  TYPE string.
    DATA mv_lead_days TYPE i.

    METHODS alpha_input
      IMPORTING
        iv_value        TYPE string
        iv_length       TYPE i
      RETURNING
        VALUE(rv_value) TYPE string.

    METHODS sap_unit
      IMPORTING
        iv_unit_iso     TYPE string
      RETURNING
        VALUE(rv_unit)  TYPE string.
ENDCLASS.


CLASS zcl_sd_idoc_bapi_creator IMPLEMENTATION.

  METHOD constructor.
    mv_doc_type = iv_doc_type.
    mv_lead_days = iv_lead_days.
  ENDMETHOD.

  METHOD zif_sd_idoc_order_creator~create_order.
    DATA ls_header TYPE bapisdhd1.
    DATA lt_items TYPE STANDARD TABLE OF bapisditm.
    DATA lt_partners TYPE STANDARD TABLE OF bapiparnr.
    DATA lt_schedules TYPE STANDARD TABLE OF bapischdl.
    DATA lt_return TYPE STANDARD TABLE OF bapiret2.
    DATA lv_salesdocument TYPE c LENGTH 10.

    ls_header-doc_type = mv_doc_type.
    ls_header-sales_org = is_order-sales_org.
    ls_header-distr_chan = is_order-distr_chan.
    ls_header-division = is_order-division.
    ls_header-purch_no_c = is_order-external_ref.
    ls_header-purch_date = is_order-ext_ref_date.
    ls_header-req_date_h = sy-datum + mv_lead_days.

    APPEND VALUE #( partn_role = 'AG'
                    partn_numb = alpha_input(
                      iv_value = is_order-sold_to
                      iv_length = 10 ) )
      TO lt_partners.
    IF is_order-ship_to IS NOT INITIAL.
      APPEND VALUE #( partn_role = 'WE'
                      partn_numb = alpha_input(
                        iv_value = is_order-ship_to
                        iv_length = 10 ) )
        TO lt_partners.
    ENDIF.

    LOOP AT is_order-items INTO DATA(ls_item).
      DATA(lv_unit) = sap_unit( ls_item-unit_iso ).
      IF lv_unit <> ls_item-unit_iso.
        APPEND |Unit { ls_item-unit_iso } (ISO) mapped to { lv_unit } (SAP)|
          TO rs_result-messages.
      ENDIF.
      APPEND VALUE #( itm_number = ls_item-posex
                      material   = alpha_input(
                        iv_value = ls_item-material
                        iv_length = 18 )
                      target_qty = ls_item-quantity
                      target_qu  = lv_unit )
        TO lt_items.
      APPEND VALUE #( itm_number = ls_item-posex
                      sched_line = '0001'
                      req_date   = sy-datum + mv_lead_days
                      req_qty    = ls_item-quantity )
        TO lt_schedules.
    ENDLOOP.

    CALL FUNCTION 'BAPI_SALESORDER_CREATEFROMDAT2'
      EXPORTING
        order_header_in = ls_header
      IMPORTING
        salesdocument   = lv_salesdocument
      TABLES
        return          = lt_return
        order_items_in  = lt_items
        order_partners  = lt_partners
        order_schedules_in = lt_schedules.

    DATA lv_has_error TYPE abap_bool.
    LOOP AT lt_return INTO DATA(ls_return).
      APPEND |{ ls_return-type } { ls_return-id } { ls_return-number }: { ls_return-message }|
        TO rs_result-messages.
      IF ls_return-type = 'E' OR ls_return-type = 'A'.
        lv_has_error = abap_true.
      ENDIF.
    ENDLOOP.

    IF lv_has_error = abap_true OR lv_salesdocument IS INITIAL.
      CALL FUNCTION 'BAPI_TRANSACTION_ROLLBACK'.
      rs_result-success = abap_false.
      RETURN.
    ENDIF.

    CALL FUNCTION 'BAPI_TRANSACTION_COMMIT'
      EXPORTING
        wait = 'X'.
    rs_result-success = abap_true.
    rs_result-order_number = condense( lv_salesdocument ).
  ENDMETHOD.

  METHOD alpha_input.
    " CONVERSION_EXIT_ALPHA_INPUT pads numeric external
    " numbers to internal format; alphanumeric numbers pass
    " through unchanged. Length is the DDIC field length of
    " the target (KUNNR 10, MATNR 18 in the classic model;
    " confirm in the target system, S/4 material numbers
    " can be longer).
    DATA lv_buffer TYPE c LENGTH 40.
    lv_buffer = iv_value.
    CALL FUNCTION 'CONVERSION_EXIT_ALPHA_INPUT'
      EXPORTING
        input  = lv_buffer
      IMPORTING
        output = lv_buffer.
    rv_value = lv_buffer(iv_length).
  ENDMETHOD.

  METHOD sap_unit.
    rv_unit = iv_unit_iso.
    IF iv_unit_iso IS INITIAL.
      RETURN.
    ENDIF.
    SELECT SINGLE msehi
      FROM t006
      WHERE isocode = @iv_unit_iso
      INTO @DATA(lv_msehi).
    IF sy-subrc = 0.
      rv_unit = lv_msehi.
    ENDIF.
  ENDMETHOD.
ENDCLASS.
