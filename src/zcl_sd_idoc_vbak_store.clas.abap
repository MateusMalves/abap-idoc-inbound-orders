*&---------------------------------------------------------------------*
*& Class ZCL_SD_IDOC_VBAK_STORE
*&---------------------------------------------------------------------*
*& Idempotency lookup against VBAK: an order already exists
*& for this sold-to party with this customer PO number
*& (BSTNK). That proves existence, not content identity -
*& VBAK does not store the IDoc fingerprint - so a hit is
*& reported as UNKNOWN and the handler treats it as a
*& duplicate. Creating a second order because content
*& comparison was unavailable is the failure this avoids.
*&
*& Honest limits, stated for the real project this becomes:
*&  - BSTNK is 20 characters in the classic model; a longer
*&    external reference truncates and can false-match.
*&  - Two legitimate orders can share a PO number across
*&    time for some partners; whether (partner, PO) is a
*&    unique key is a partner-agreement question.
*&  - The production-grade version is a Z table written in
*&    the same LUW as the order creation, storing partner,
*&    external reference, fingerprint, IDoc number and order
*&    number, with a unique key on (partner, reference).
*&    That turns UNKNOWN into SAME/DIFFERENT and closes the
*&    race between two IDocs processed in parallel.
*&---------------------------------------------------------------------*
CLASS zcl_sd_idoc_vbak_store DEFINITION
  PUBLIC
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.
    INTERFACES zif_sd_idoc_order_store.
ENDCLASS.


CLASS zcl_sd_idoc_vbak_store IMPLEMENTATION.

  METHOD zif_sd_idoc_order_store~find_existing.
    DATA lv_kunnr TYPE c LENGTH 10.
    lv_kunnr = iv_partner.
    CALL FUNCTION 'CONVERSION_EXIT_ALPHA_INPUT'
      EXPORTING
        input  = lv_kunnr
      IMPORTING
        output = lv_kunnr.

    DATA(lv_bstnk) = iv_external_ref.

    SELECT vbeln, bstnk, audat
      FROM vbak
      WHERE kunnr = @lv_kunnr
        AND bstnk = @lv_bstnk
      ORDER BY audat DESCENDING
      INTO TABLE @DATA(lt_orders)
      UP TO 5 ROWS.

    IF lt_orders IS INITIAL.
      rs_existing-state = zif_sd_idoc_order_store=>co_not_found.
      RETURN.
    ENDIF.

    rs_existing-state = zif_sd_idoc_order_store=>co_unknown.
    rs_existing-order_number = lt_orders[ 1 ]-vbeln.
    rs_existing-message =
      |{ lines( lt_orders ) } existing order(s) for this PO number; content not comparable via VBAK|.
  ENDMETHOD.
ENDCLASS.
