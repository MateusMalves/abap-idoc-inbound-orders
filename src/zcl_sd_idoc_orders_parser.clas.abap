*&---------------------------------------------------------------------*
*& Class ZCL_SD_IDOC_ORDERS_PARSER
*&---------------------------------------------------------------------*
*& Turns a raw inbound ORDERS IDoc (control record + data
*& records, the EDIDC/EDIDD shape) into a validated sales-order
*& snapshot, or into a list of findings that say exactly why
*& not. No database, no BAPI, no status writing: parsing and
*& validation only, so every rule is unit-testable without an
*& IDoc ever existing.
*&
*& An IDoc is a message, not a document. Segments are the
*& payload schema (E1EDK01 header, E1EDKA1 partners, E1EDP01
*& items, E1EDP19 material identification under its item),
*& qualifiers are the discriminator fields inside a segment
*& (E1EDK02-QUALF '001' = customer purchase order number,
*& E1EDK14-QUALF '006'/'007'/'008' = sales org / distribution
*& channel / division), and hierarchy (SEGNUM/PSGNUM) is how
*& a child segment knows its parent. This class reads all
*& three explicitly instead of flattening the IDoc and hoping.
*&
*& Severity split, same discipline as the other rungs:
*& structural problems are errors and stop the posting (no
*& header, no sold-to party, item without material or with
*& quantity <= 0, duplicate item number); oddities a partner
*& may have intended are warnings (no ship-to, unknown
*& segment ignored for forward compatibility, missing sales
*& area that determination might still supply).
*&
*& Segment layouts below mirror the standard segment
*& definitions for the fields this parser reads. Before any
*& productive use they must be confirmed against WE31/SE11 in
*& the target system, and the material qualifier mapping
*& (E1EDP19) against the partner agreement: which qualifier
*& carries "our" material number is a mapping-spec decision
*& per partner, not a universal constant.
*&---------------------------------------------------------------------*
CLASS zcl_sd_idoc_orders_parser DEFINITION
  PUBLIC
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.
    CONSTANTS co_severity_error   TYPE c LENGTH 1 VALUE 'E'.
    CONSTANTS co_severity_warning TYPE c LENGTH 1 VALUE 'W'.

    CONSTANTS co_direction_outbound TYPE c LENGTH 1 VALUE '1'.
    CONSTANTS co_direction_inbound  TYPE c LENGTH 1 VALUE '2'.

    " E1EDP19 qualifiers accepted as material identification,
    " in preference order. Confirm per partner agreement.
    CONSTANTS co_mat_qualifier_preferred TYPE c LENGTH 3 VALUE '003'.
    CONSTANTS co_mat_qualifier_fallback  TYPE c LENGTH 3 VALUE '001'.

    " Control record snapshot (EDIDC fields this project uses).
    TYPES: BEGIN OF ty_control,
             docnum    TYPE string,
             status    TYPE string,
             direction TYPE c LENGTH 1,
             mestyp    TYPE string,
             idoctp    TYPE string,
             sndprn    TYPE string,
             sndprt    TYPE string,
             rcvprn    TYPE string,
           END OF ty_control.

    " One data record (EDIDD): segment name, hierarchy and the
    " raw 1000-character payload exactly as stored in SDATA.
    TYPES: BEGIN OF ty_segment,
             segnum TYPE i,
             psgnum TYPE i,
             hlevel TYPE i,
             segnam TYPE string,
             sdata  TYPE string,
           END OF ty_segment.
    TYPES ty_segments TYPE STANDARD TABLE OF ty_segment
      WITH EMPTY KEY.

    TYPES: BEGIN OF ty_partner,
             role   TYPE string,
             number TYPE string,
             name   TYPE string,
           END OF ty_partner.
    TYPES ty_partners TYPE STANDARD TABLE OF ty_partner
      WITH EMPTY KEY.

    TYPES: BEGIN OF ty_item,
             posex    TYPE i,
             material TYPE string,
             quantity TYPE p LENGTH 8 DECIMALS 3,
             unit_iso TYPE string,
           END OF ty_item.
    TYPES ty_items TYPE STANDARD TABLE OF ty_item
      WITH EMPTY KEY.

    TYPES: BEGIN OF ty_order,
             doc_type     TYPE string,
             currency_iso TYPE string,
             external_ref TYPE string,
             ext_ref_date TYPE d,
             sales_org    TYPE string,
             distr_chan   TYPE string,
             division     TYPE string,
             sold_to      TYPE string,
             ship_to      TYPE string,
             partners     TYPE ty_partners,
             items        TYPE ty_items,
           END OF ty_order.

    TYPES: BEGIN OF ty_finding,
             severity TYPE c LENGTH 1,
             code     TYPE string,
             segment  TYPE string,
             message  TYPE string,
           END OF ty_finding.
    TYPES ty_findings TYPE STANDARD TABLE OF ty_finding
      WITH EMPTY KEY.

    TYPES: BEGIN OF ty_result,
             order       TYPE ty_order,
             findings    TYPE ty_findings,
             fingerprint TYPE string,
             is_valid    TYPE abap_bool,
           END OF ty_result.

    METHODS parse
      IMPORTING
        is_control       TYPE ty_control
        it_segments      TYPE ty_segments
      RETURNING
        VALUE(rs_result) TYPE ty_result.

  PRIVATE SECTION.
    " Segment layouts for the fields read here (see header:
    " confirm against WE31 in the target system).
    TYPES: BEGIN OF ty_e1edk01,
             action     TYPE c LENGTH 3,
             kzabs      TYPE c LENGTH 1,
             curcy      TYPE c LENGTH 3,
             hwaer      TYPE c LENGTH 3,
             wkurs      TYPE c LENGTH 12,
             zterm      TYPE c LENGTH 17,
             kundeuinr  TYPE c LENGTH 20,
             eigenuinr  TYPE c LENGTH 20,
             bsart      TYPE c LENGTH 4,
             belnr      TYPE c LENGTH 35,
           END OF ty_e1edk01.

    TYPES: BEGIN OF ty_e1edk02,
             qualf TYPE c LENGTH 3,
             belnr TYPE c LENGTH 35,
             datum TYPE c LENGTH 8,
             uzeit TYPE c LENGTH 6,
           END OF ty_e1edk02.

    TYPES: BEGIN OF ty_e1edk14,
             qualf TYPE c LENGTH 3,
             orgid TYPE c LENGTH 35,
           END OF ty_e1edk14.

    TYPES: BEGIN OF ty_e1edka1,
             parvw TYPE c LENGTH 3,
             partn TYPE c LENGTH 17,
             lifnr TYPE c LENGTH 17,
             name1 TYPE c LENGTH 35,
           END OF ty_e1edka1.

    TYPES: BEGIN OF ty_e1edp01,
             posex TYPE c LENGTH 6,
             action TYPE c LENGTH 3,
             pstyp TYPE c LENGTH 1,
             kzabs TYPE c LENGTH 1,
             menge TYPE c LENGTH 15,
             menee TYPE c LENGTH 3,
           END OF ty_e1edp01.

    TYPES: BEGIN OF ty_e1edp19,
             qualf TYPE c LENGTH 3,
             idtnr TYPE c LENGTH 35,
             ktext TYPE c LENGTH 70,
           END OF ty_e1edp19.

    TYPES: BEGIN OF ty_item_work,
             segnum TYPE i,
             item   TYPE ty_item,
           END OF ty_item_work.
    TYPES ty_items_work TYPE STANDARD TABLE OF ty_item_work
      WITH EMPTY KEY.

    TYPES: BEGIN OF ty_material_id,
             psgnum TYPE i,
             qualf  TYPE string,
             idtnr  TYPE string,
           END OF ty_material_id.
    TYPES ty_material_ids TYPE STANDARD TABLE OF ty_material_id
      WITH EMPTY KEY.

    METHODS add_finding
      IMPORTING
        iv_severity TYPE c
        iv_code     TYPE string
        iv_segment  TYPE string
        iv_message  TYPE string
      CHANGING
        ct_findings TYPE ty_findings.

    METHODS is_known_ignored
      IMPORTING
        iv_segnam        TYPE string
      RETURNING
        VALUE(rv_known)  TYPE abap_bool.

    METHODS build_fingerprint
      IMPORTING
        is_order             TYPE ty_order
      RETURNING
        VALUE(rv_fingerprint) TYPE string.
ENDCLASS.


CLASS zcl_sd_idoc_orders_parser IMPLEMENTATION.

  METHOD parse.
    DATA lv_header_count TYPE i.
    DATA lv_header_belnr TYPE string.
    DATA lt_items_work TYPE ty_items_work.
    DATA lt_materials TYPE ty_material_ids.

    " The control record is the envelope: wrong message type
    " or an outbound IDoc reaching an inbound parser is a
    " routing error, and routing errors must fail closed
    " before any segment is interpreted.
    IF is_control-mestyp IS NOT INITIAL
        AND is_control-mestyp <> 'ORDERS'.
      add_finding(
        EXPORTING iv_severity = co_severity_error
                  iv_code     = 'WRONG_MESSAGE_TYPE'
                  iv_segment  = 'EDIDC'
                  iv_message  = |MESTYP { is_control-mestyp } is not ORDERS|
        CHANGING  ct_findings = rs_result-findings ).
    ENDIF.
    IF is_control-direction = co_direction_outbound.
      add_finding(
        EXPORTING iv_severity = co_severity_error
                  iv_code     = 'WRONG_DIRECTION'
                  iv_segment  = 'EDIDC'
                  iv_message  = 'Outbound IDoc (DIRECT=1) in inbound parser'
        CHANGING  ct_findings = rs_result-findings ).
    ENDIF.
    IF is_control-idoctp IS NOT INITIAL
        AND is_control-idoctp NP 'ORDERS*'.
      add_finding(
        EXPORTING iv_severity = co_severity_warning
                  iv_code     = 'UNEXPECTED_IDOCTP'
                  iv_segment  = 'EDIDC'
                  iv_message  = |IDOCTP { is_control-idoctp } is not an ORDERS basic type|
        CHANGING  ct_findings = rs_result-findings ).
    ENDIF.

    LOOP AT it_segments INTO DATA(ls_segment).
      CASE ls_segment-segnam.
        WHEN 'E1EDK01'.
          lv_header_count = lv_header_count + 1.
          DATA ls_k01 TYPE ty_e1edk01.
          ls_k01 = ls_segment-sdata.
          rs_result-order-currency_iso = condense( ls_k01-curcy ).
          rs_result-order-doc_type = condense( ls_k01-bsart ).
          lv_header_belnr = condense( ls_k01-belnr ).

        WHEN 'E1EDK02'.
          DATA ls_k02 TYPE ty_e1edk02.
          ls_k02 = ls_segment-sdata.
          " Qualifier 001: customer purchase order number.
          " This is the idempotency key of the whole flow, so
          " it is read from the qualified segment, not guessed
          " from whichever reference happens to be present.
          IF ls_k02-qualf = '001'.
            rs_result-order-external_ref = condense( ls_k02-belnr ).
            IF ls_k02-datum CO '0123456789'
                AND strlen( condense( ls_k02-datum ) ) = 8.
              rs_result-order-ext_ref_date = ls_k02-datum.
            ENDIF.
          ENDIF.

        WHEN 'E1EDK14'.
          DATA ls_k14 TYPE ty_e1edk14.
          ls_k14 = ls_segment-sdata.
          CASE ls_k14-qualf.
            WHEN '006'.
              rs_result-order-sales_org = condense( ls_k14-orgid ).
            WHEN '007'.
              rs_result-order-distr_chan = condense( ls_k14-orgid ).
            WHEN '008'.
              rs_result-order-division = condense( ls_k14-orgid ).
          ENDCASE.

        WHEN 'E1EDKA1'.
          DATA ls_ka1 TYPE ty_e1edka1.
          ls_ka1 = ls_segment-sdata.
          DATA(ls_partner) = VALUE ty_partner(
            role   = condense( ls_ka1-parvw )
            number = condense( ls_ka1-partn )
            name   = condense( ls_ka1-name1 ) ).
          APPEND ls_partner TO rs_result-order-partners.
          CASE ls_partner-role.
            WHEN 'AG'.
              IF rs_result-order-sold_to IS INITIAL.
                rs_result-order-sold_to = ls_partner-number.
              ELSE.
                add_finding(
                  EXPORTING iv_severity = co_severity_warning
                            iv_code     = 'DUPLICATE_SOLD_TO'
                            iv_segment  = 'E1EDKA1'
                            iv_message  = 'Second AG partner ignored, first one wins'
                  CHANGING  ct_findings = rs_result-findings ).
              ENDIF.
            WHEN 'WE'.
              IF rs_result-order-ship_to IS INITIAL.
                rs_result-order-ship_to = ls_partner-number.
              ENDIF.
          ENDCASE.

        WHEN 'E1EDP01'.
          DATA ls_p01 TYPE ty_e1edp01.
          ls_p01 = ls_segment-sdata.
          DATA ls_item TYPE ty_item.
          CLEAR ls_item.
          DATA(lv_posex) = condense( ls_p01-posex ).
          IF lv_posex CO '0123456789' AND lv_posex IS NOT INITIAL.
            ls_item-posex = lv_posex.
          ELSE.
            add_finding(
              EXPORTING iv_severity = co_severity_error
                        iv_code     = 'ITEM_NUMBER_INVALID'
                        iv_segment  = 'E1EDP01'
                        iv_message  = |POSEX '{ lv_posex }' is not numeric|
              CHANGING  ct_findings = rs_result-findings ).
          ENDIF.
          " MENGE travels as character in the segment. A
          " non-numeric quantity is a data error in the
          " message, reported as such - never a dump in the
          " inbound function module.
          TRY.
              ls_item-quantity = condense( ls_p01-menge ).
            CATCH cx_sy_conversion_no_number.
              add_finding(
                EXPORTING iv_severity = co_severity_error
                          iv_code     = 'QUANTITY_NOT_NUMERIC'
                          iv_segment  = 'E1EDP01'
                          iv_message  = |MENGE '{ condense( ls_p01-menge ) }' is not numeric|
                CHANGING  ct_findings = rs_result-findings ).
          ENDTRY.
          ls_item-unit_iso = condense( ls_p01-menee ).
          APPEND VALUE #( segnum = ls_segment-segnum
                          item   = ls_item )
            TO lt_items_work.

        WHEN 'E1EDP19'.
          DATA ls_p19 TYPE ty_e1edp19.
          ls_p19 = ls_segment-sdata.
          APPEND VALUE #( psgnum = ls_segment-psgnum
                          qualf  = condense( ls_p19-qualf )
                          idtnr  = condense( ls_p19-idtnr ) )
            TO lt_materials.

        WHEN OTHERS.
          IF is_known_ignored( ls_segment-segnam ) = abap_false.
            " Unknown segment: ignore and report, do not fail.
            " Partners add segments over time; an inbound
            " handler that breaks on every addition turns a
            " compatible change into an outage. The warning
            " keeps the addition visible in the status text.
            add_finding(
              EXPORTING iv_severity = co_severity_warning
                        iv_code     = 'UNKNOWN_SEGMENT_IGNORED'
                        iv_segment  = ls_segment-segnam
                        iv_message  = |Segment { ls_segment-segnam } not read by this parser|
              CHANGING  ct_findings = rs_result-findings ).
          ENDIF.
      ENDCASE.
    ENDLOOP.

    " Attach material identification to its item through the
    " hierarchy (PSGNUM = the E1EDP01 SEGNUM), preferring the
    " configured qualifier and falling back to the other one.
    LOOP AT lt_items_work INTO DATA(ls_work).
      DATA(lv_material) = ``.
      LOOP AT lt_materials INTO DATA(ls_mat)
          WHERE psgnum = ls_work-segnum
            AND qualf = co_mat_qualifier_preferred.
        lv_material = ls_mat-idtnr.
        EXIT.
      ENDLOOP.
      IF lv_material IS INITIAL.
        LOOP AT lt_materials INTO ls_mat
            WHERE psgnum = ls_work-segnum
              AND qualf = co_mat_qualifier_fallback.
          lv_material = ls_mat-idtnr.
          EXIT.
        ENDLOOP.
      ENDIF.
      ls_work-item-material = lv_material.
      APPEND ls_work-item TO rs_result-order-items.
    ENDLOOP.
    SORT rs_result-order-items BY posex.

    IF rs_result-order-external_ref IS INITIAL
        AND lv_header_belnr IS NOT INITIAL.
      rs_result-order-external_ref = lv_header_belnr.
    ENDIF.

    " ---- Whole-message validation -------------------------
    IF lv_header_count = 0.
      add_finding(
        EXPORTING iv_severity = co_severity_error
                  iv_code     = 'HEADER_MISSING'
                  iv_segment  = 'E1EDK01'
                  iv_message  = 'No E1EDK01 header segment'
        CHANGING  ct_findings = rs_result-findings ).
    ELSEIF lv_header_count > 1.
      add_finding(
        EXPORTING iv_severity = co_severity_error
                  iv_code     = 'HEADER_DUPLICATED'
                  iv_segment  = 'E1EDK01'
                  iv_message  = |{ lv_header_count } E1EDK01 segments, expected one|
        CHANGING  ct_findings = rs_result-findings ).
    ENDIF.

    IF rs_result-order-currency_iso IS INITIAL.
      add_finding(
        EXPORTING iv_severity = co_severity_error
                  iv_code     = 'CURRENCY_MISSING'
                  iv_segment  = 'E1EDK01'
                  iv_message  = 'E1EDK01-CURCY (ISO currency) is empty'
        CHANGING  ct_findings = rs_result-findings ).
    ENDIF.

    IF rs_result-order-sold_to IS INITIAL.
      add_finding(
        EXPORTING iv_severity = co_severity_error
                  iv_code     = 'SOLD_TO_MISSING'
                  iv_segment  = 'E1EDKA1'
                  iv_message  = 'No AG (sold-to) partner segment'
        CHANGING  ct_findings = rs_result-findings ).
    ENDIF.
    IF rs_result-order-ship_to IS INITIAL.
      add_finding(
        EXPORTING iv_severity = co_severity_warning
                  iv_code     = 'SHIP_TO_MISSING'
                  iv_segment  = 'E1EDKA1'
                  iv_message  = 'No WE (ship-to) partner, SD will propose sold-to'
        CHANGING  ct_findings = rs_result-findings ).
    ENDIF.

    IF rs_result-order-sales_org IS INITIAL.
      add_finding(
        EXPORTING iv_severity = co_severity_warning
                  iv_code     = 'SALES_ORG_MISSING'
                  iv_segment  = 'E1EDK14'
                  iv_message  = 'No E1EDK14 qualifier 006, sales org must be determined elsewhere'
        CHANGING  ct_findings = rs_result-findings ).
    ENDIF.

    IF rs_result-order-external_ref IS INITIAL.
      add_finding(
        EXPORTING iv_severity = co_severity_warning
                  iv_code     = 'EXTERNAL_REF_MISSING'
                  iv_segment  = 'E1EDK02'
                  iv_message  = 'No customer PO number (E1EDK02/001): idempotency key absent'
        CHANGING  ct_findings = rs_result-findings ).
    ENDIF.

    IF rs_result-order-items IS INITIAL.
      add_finding(
        EXPORTING iv_severity = co_severity_error
                  iv_code     = 'NO_ITEMS'
                  iv_segment  = 'E1EDP01'
                  iv_message  = 'No E1EDP01 item segments'
        CHANGING  ct_findings = rs_result-findings ).
    ENDIF.

    DATA lv_previous_posex TYPE i.
    LOOP AT rs_result-order-items INTO DATA(ls_check).
      IF ls_check-posex = lv_previous_posex
          AND ls_check-posex <> 0.
        add_finding(
          EXPORTING iv_severity = co_severity_error
                    iv_code     = 'ITEM_DUPLICATED'
                    iv_segment  = 'E1EDP01'
                    iv_message  = |Item number { ls_check-posex } appears twice|
          CHANGING  ct_findings = rs_result-findings ).
      ENDIF.
      lv_previous_posex = ls_check-posex.

      IF ls_check-material IS INITIAL.
        add_finding(
          EXPORTING iv_severity = co_severity_error
                    iv_code     = 'MATERIAL_MISSING'
                    iv_segment  = 'E1EDP19'
                    iv_message  = |Item { ls_check-posex } has no material identification|
          CHANGING  ct_findings = rs_result-findings ).
      ENDIF.
      IF ls_check-quantity <= 0.
        add_finding(
          EXPORTING iv_severity = co_severity_error
                    iv_code     = 'QUANTITY_NOT_POSITIVE'
                    iv_segment  = 'E1EDP01'
                    iv_message  = |Item { ls_check-posex } quantity { ls_check-quantity } is not positive|
          CHANGING  ct_findings = rs_result-findings ).
      ENDIF.
      IF ls_check-unit_iso IS INITIAL.
        add_finding(
          EXPORTING iv_severity = co_severity_warning
                    iv_code     = 'UNIT_MISSING'
                    iv_segment  = 'E1EDP01'
                    iv_message  = |Item { ls_check-posex } has no ISO unit (MENEE)|
          CHANGING  ct_findings = rs_result-findings ).
      ENDIF.
    ENDLOOP.

    rs_result-fingerprint = build_fingerprint( rs_result-order ).
    rs_result-is_valid = xsdbool(
      NOT line_exists( rs_result-findings[
        severity = co_severity_error ] ) ).
  ENDMETHOD.

  METHOD add_finding.
    APPEND VALUE #( severity = iv_severity
                    code     = iv_code
                    segment  = iv_segment
                    message  = iv_message )
      TO ct_findings.
  ENDMETHOD.

  METHOD is_known_ignored.
    " Standard ORDERS segments this parser deliberately does
    " not read (dates, conditions, totals, texts). Listing
    " them keeps the unknown-segment warning meaningful: it
    " fires for what is genuinely new, not for the standard.
    CASE iv_segnam.
      WHEN 'E1EDK03' OR 'E1EDK04' OR 'E1EDK05' OR 'E1EDK06'
        OR 'E1EDK17' OR 'E1EDK18' OR 'E1EDKT1' OR 'E1EDKT2'
        OR 'E1EDP02' OR 'E1EDP03' OR 'E1EDP04' OR 'E1EDP05'
        OR 'E1EDP20' OR 'E1EDPT1' OR 'E1EDPT2' OR 'E1EDS01'
        OR 'E1EDC01' OR 'E1EDC02' OR 'E1EDC03'.
        rv_known = abap_true.
      WHEN OTHERS.
        rv_known = abap_false.
    ENDCASE.
  ENDMETHOD.

  METHOD build_fingerprint.
    " Canonical content identity of the order: same partner,
    " same external reference and same items in the same
    " order produce the same string. This is what lets the
    " handler tell a harmless re-send (identical content)
    " from a dangerous one (same PO number, changed items).
    rv_fingerprint =
      |{ is_order-sold_to }\|{ is_order-external_ref }| &&
      |\|{ is_order-currency_iso }\||.
    LOOP AT is_order-items INTO DATA(ls_item).
      rv_fingerprint = rv_fingerprint &&
        |{ ls_item-posex }:{ ls_item-material }:| &&
        |{ ls_item-quantity }:{ ls_item-unit_iso };|.
    ENDLOOP.
  ENDMETHOD.
ENDCLASS.
