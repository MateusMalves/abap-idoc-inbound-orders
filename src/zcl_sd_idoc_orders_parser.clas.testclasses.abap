*&---------------------------------------------------------------------*
*& ABAP Unit tests for ZCL_SD_IDOC_ORDERS_PARSER.
*& Segments are built at their real offsets in SDATA, so the
*& tests prove the layout reading, the qualifier handling,
*& the hierarchy attach and every validation rule - with no
*& IDoc, no WE02 and no database. Not executed in this
*& environment (no SAP system) - see README.
*&---------------------------------------------------------------------*
CLASS ltcl_idoc_parser DEFINITION FINAL FOR TESTING
  DURATION SHORT
  RISK LEVEL HARMLESS.

  PRIVATE SECTION.
    DATA mo_cut TYPE REF TO zcl_sd_idoc_orders_parser.

    METHODS setup.
    METHODS valid_orders_idoc_parses FOR TESTING.
    METHODS material_attaches_via_hierarchy FOR TESTING.
    METHODS preferred_material_qualifier_wins FOR TESTING.
    METHODS unknown_segment_warns_not_fails FOR TESTING.
    METHODS known_segment_ignored_silently FOR TESTING.
    METHODS missing_header_blocks FOR TESTING.
    METHODS duplicated_header_blocks FOR TESTING.
    METHODS missing_sold_to_blocks FOR TESTING.
    METHODS missing_ship_to_only_warns FOR TESTING.
    METHODS missing_currency_blocks FOR TESTING.
    METHODS no_items_blocks FOR TESTING.
    METHODS item_without_material_blocks FOR TESTING.
    METHODS zero_quantity_blocks FOR TESTING.
    METHODS non_numeric_quantity_blocks FOR TESTING.
    METHODS duplicate_item_blocks FOR TESTING.
    METHODS wrong_message_type_blocks FOR TESTING.
    METHODS outbound_direction_blocks FOR TESTING.
    METHODS fingerprint_is_content_identity FOR TESTING.

    METHODS control
      RETURNING
        VALUE(rs_control)
          TYPE zcl_sd_idoc_orders_parser=>ty_control.
    METHODS valid_segments
      RETURNING
        VALUE(rt_segments)
          TYPE zcl_sd_idoc_orders_parser=>ty_segments.
    METHODS segment
      IMPORTING
        iv_segnum        TYPE i
        iv_psgnum        TYPE i
        iv_segnam        TYPE string
        iv_sdata         TYPE string
      RETURNING
        VALUE(rs_segment)
          TYPE zcl_sd_idoc_orders_parser=>ty_segment.
    METHODS header_sdata
      RETURNING
        VALUE(rv_sdata) TYPE string.
    METHODS has_code
      IMPORTING
        it_findings    TYPE zcl_sd_idoc_orders_parser=>ty_findings
        iv_code        TYPE string
      RETURNING
        VALUE(rv_found) TYPE abap_bool.
ENDCLASS.


CLASS ltcl_idoc_parser IMPLEMENTATION.

  METHOD setup.
    mo_cut = NEW #( ).
  ENDMETHOD.

  METHOD control.
    rs_control = VALUE #(
      docnum = '0000000000001234'
      status = '64'
      direction = '2'
      mestyp = 'ORDERS'
      idoctp = 'ORDERS05'
      sndprn = 'PARTNER01'
      sndprt = 'KU'
      rcvprn = 'SAPCLNT100' ).
  ENDMETHOD.

  METHOD segment.
    rs_segment = VALUE #( segnum = iv_segnum
                          psgnum = iv_psgnum
                          hlevel = 1
                          segnam = iv_segnam
                          sdata  = iv_sdata ).
  ENDMETHOD.

  METHOD header_sdata.
    " E1EDK01 offsets: CURCY 4/3, BSART 79/4, BELNR 83/35.
    DATA lv TYPE c LENGTH 200.
    lv+4(3) = 'EUR'.
    lv+79(4) = 'NB'.
    rv_sdata = lv.
  ENDMETHOD.

  METHOD valid_segments.
    DATA lv TYPE c LENGTH 200.

    APPEND segment( iv_segnum = 1 iv_psgnum = 0
                    iv_segnam = 'E1EDK01'
                    iv_sdata = header_sdata( ) )
      TO rt_segments.

    " E1EDK02: QUALF 0/3, BELNR 3/35, DATUM 38/8.
    CLEAR lv.
    lv+0(3) = '001'.
    lv+3(35) = 'PO-2027-0001'.
    lv+38(8) = '20270101'.
    APPEND segment( iv_segnum = 2 iv_psgnum = 1
                    iv_segnam = 'E1EDK02' iv_sdata = lv )
      TO rt_segments.

    " E1EDK14: QUALF 0/3, ORGID 3/35.
    CLEAR lv. lv+0(3) = '006'. lv+3(35) = '1000'.
    APPEND segment( iv_segnum = 3 iv_psgnum = 1
                    iv_segnam = 'E1EDK14' iv_sdata = lv )
      TO rt_segments.
    CLEAR lv. lv+0(3) = '007'. lv+3(35) = '10'.
    APPEND segment( iv_segnum = 4 iv_psgnum = 1
                    iv_segnam = 'E1EDK14' iv_sdata = lv )
      TO rt_segments.
    CLEAR lv. lv+0(3) = '008'. lv+3(35) = '00'.
    APPEND segment( iv_segnum = 5 iv_psgnum = 1
                    iv_segnam = 'E1EDK14' iv_sdata = lv )
      TO rt_segments.

    " E1EDKA1: PARVW 0/3, PARTN 3/17, NAME1 37/35.
    CLEAR lv. lv+0(3) = 'AG'. lv+3(17) = '1000123'.
    lv+37(35) = 'Customer AG'.
    APPEND segment( iv_segnum = 6 iv_psgnum = 1
                    iv_segnam = 'E1EDKA1' iv_sdata = lv )
      TO rt_segments.
    CLEAR lv. lv+0(3) = 'WE'. lv+3(17) = '1000456'.
    APPEND segment( iv_segnum = 7 iv_psgnum = 1
                    iv_segnam = 'E1EDKA1' iv_sdata = lv )
      TO rt_segments.

    " E1EDP01: POSEX 0/6, MENGE 11/15, MENEE 26/3.
    CLEAR lv. lv+0(6) = '000010'. lv+11(15) = '2.000'.
    lv+26(3) = 'PCE'.
    APPEND segment( iv_segnum = 8 iv_psgnum = 1
                    iv_segnam = 'E1EDP01' iv_sdata = lv )
      TO rt_segments.

    " E1EDP19: QUALF 0/3, IDTNR 3/35. Parent = item seg 8.
    CLEAR lv. lv+0(3) = '003'. lv+3(35) = 'MAT-100'.
    APPEND segment( iv_segnum = 9 iv_psgnum = 8
                    iv_segnam = 'E1EDP19' iv_sdata = lv )
      TO rt_segments.

    CLEAR lv. lv+0(6) = '000020'. lv+11(15) = '5'.
    lv+26(3) = 'PCE'.
    APPEND segment( iv_segnum = 10 iv_psgnum = 1
                    iv_segnam = 'E1EDP01' iv_sdata = lv )
      TO rt_segments.
    CLEAR lv. lv+0(3) = '003'. lv+3(35) = 'MAT-200'.
    APPEND segment( iv_segnum = 11 iv_psgnum = 10
                    iv_segnam = 'E1EDP19' iv_sdata = lv )
      TO rt_segments.
  ENDMETHOD.

  METHOD has_code.
    rv_found = xsdbool(
      line_exists( it_findings[ code = iv_code ] ) ).
  ENDMETHOD.

  METHOD valid_orders_idoc_parses.
    DATA(ls) = mo_cut->parse( is_control = control( )
                              it_segments = valid_segments( ) ).
    cl_abap_unit_assert=>assert_true( ls-is_valid ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-order-currency_iso exp = 'EUR' ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-order-external_ref exp = 'PO-2027-0001' ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-order-sales_org exp = '1000' ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-order-sold_to exp = '1000123' ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-order-ship_to exp = '1000456' ).
    cl_abap_unit_assert=>assert_equals(
      act = lines( ls-order-items ) exp = 2 ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-order-items[ 1 ]-quantity exp = 2 ).
  ENDMETHOD.

  METHOD material_attaches_via_hierarchy.
    " Swap the material segments in list order: attachment
    " must follow PSGNUM, not position in the table.
    DATA(lt) = valid_segments( ).
    DATA(ls_first_mat) = lt[ 9 ].
    lt[ 9 ] = lt[ 11 ].
    lt[ 11 ] = ls_first_mat.
    DATA(ls) = mo_cut->parse( is_control = control( )
                              it_segments = lt ).
    cl_abap_unit_assert=>assert_true( ls-is_valid ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-order-items[ 1 ]-material exp = 'MAT-100' ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-order-items[ 2 ]-material exp = 'MAT-200' ).
  ENDMETHOD.

  METHOD preferred_material_qualifier_wins.
    DATA(lt) = valid_segments( ).
    DATA lv TYPE c LENGTH 200.
    lv+0(3) = '001'. lv+3(35) = 'CUSTOMER-CODE-9'.
    APPEND segment( iv_segnum = 12 iv_psgnum = 8
                    iv_segnam = 'E1EDP19' iv_sdata = lv )
      TO lt.
    DATA(ls) = mo_cut->parse( is_control = control( )
                              it_segments = lt ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-order-items[ 1 ]-material exp = 'MAT-100' ).
  ENDMETHOD.

  METHOD unknown_segment_warns_not_fails.
    DATA(lt) = valid_segments( ).
    APPEND segment( iv_segnum = 99 iv_psgnum = 1
                    iv_segnam = 'ZE1CUSTOM' iv_sdata = '' )
      TO lt.
    DATA(ls) = mo_cut->parse( is_control = control( )
                              it_segments = lt ).
    cl_abap_unit_assert=>assert_true( ls-is_valid ).
    cl_abap_unit_assert=>assert_true(
      has_code( it_findings = ls-findings
                iv_code = 'UNKNOWN_SEGMENT_IGNORED' ) ).
  ENDMETHOD.

  METHOD known_segment_ignored_silently.
    DATA(lt) = valid_segments( ).
    APPEND segment( iv_segnum = 98 iv_psgnum = 1
                    iv_segnam = 'E1EDS01' iv_sdata = '' )
      TO lt.
    DATA(ls) = mo_cut->parse( is_control = control( )
                              it_segments = lt ).
    cl_abap_unit_assert=>assert_true( ls-is_valid ).
    cl_abap_unit_assert=>assert_false(
      has_code( it_findings = ls-findings
                iv_code = 'UNKNOWN_SEGMENT_IGNORED' ) ).
  ENDMETHOD.

  METHOD missing_header_blocks.
    DATA(lt) = valid_segments( ).
    DELETE lt WHERE segnam = 'E1EDK01'.
    DATA(ls) = mo_cut->parse( is_control = control( )
                              it_segments = lt ).
    cl_abap_unit_assert=>assert_false( ls-is_valid ).
    cl_abap_unit_assert=>assert_true(
      has_code( it_findings = ls-findings
                iv_code = 'HEADER_MISSING' ) ).
  ENDMETHOD.

  METHOD duplicated_header_blocks.
    DATA(lt) = valid_segments( ).
    APPEND segment( iv_segnum = 97 iv_psgnum = 0
                    iv_segnam = 'E1EDK01'
                    iv_sdata = header_sdata( ) )
      TO lt.
    DATA(ls) = mo_cut->parse( is_control = control( )
                              it_segments = lt ).
    cl_abap_unit_assert=>assert_false( ls-is_valid ).
    cl_abap_unit_assert=>assert_true(
      has_code( it_findings = ls-findings
                iv_code = 'HEADER_DUPLICATED' ) ).
  ENDMETHOD.

  METHOD missing_sold_to_blocks.
    DATA(lt) = valid_segments( ).
    DELETE lt WHERE segnum = 6.
    DATA(ls) = mo_cut->parse( is_control = control( )
                              it_segments = lt ).
    cl_abap_unit_assert=>assert_false( ls-is_valid ).
    cl_abap_unit_assert=>assert_true(
      has_code( it_findings = ls-findings
                iv_code = 'SOLD_TO_MISSING' ) ).
  ENDMETHOD.

  METHOD missing_ship_to_only_warns.
    DATA(lt) = valid_segments( ).
    DELETE lt WHERE segnum = 7.
    DATA(ls) = mo_cut->parse( is_control = control( )
                              it_segments = lt ).
    cl_abap_unit_assert=>assert_true( ls-is_valid ).
    cl_abap_unit_assert=>assert_true(
      has_code( it_findings = ls-findings
                iv_code = 'SHIP_TO_MISSING' ) ).
  ENDMETHOD.

  METHOD missing_currency_blocks.
    DATA(lt) = valid_segments( ).
    DATA lv TYPE c LENGTH 200.
    lt[ 1 ]-sdata = lv.
    DATA(ls) = mo_cut->parse( is_control = control( )
                              it_segments = lt ).
    cl_abap_unit_assert=>assert_false( ls-is_valid ).
    cl_abap_unit_assert=>assert_true(
      has_code( it_findings = ls-findings
                iv_code = 'CURRENCY_MISSING' ) ).
  ENDMETHOD.

  METHOD no_items_blocks.
    DATA(lt) = valid_segments( ).
    DELETE lt WHERE segnam = 'E1EDP01' OR segnam = 'E1EDP19'.
    DATA(ls) = mo_cut->parse( is_control = control( )
                              it_segments = lt ).
    cl_abap_unit_assert=>assert_false( ls-is_valid ).
    cl_abap_unit_assert=>assert_true(
      has_code( it_findings = ls-findings
                iv_code = 'NO_ITEMS' ) ).
  ENDMETHOD.

  METHOD item_without_material_blocks.
    DATA(lt) = valid_segments( ).
    DELETE lt WHERE segnum = 9.
    DATA(ls) = mo_cut->parse( is_control = control( )
                              it_segments = lt ).
    cl_abap_unit_assert=>assert_false( ls-is_valid ).
    cl_abap_unit_assert=>assert_true(
      has_code( it_findings = ls-findings
                iv_code = 'MATERIAL_MISSING' ) ).
  ENDMETHOD.

  METHOD zero_quantity_blocks.
    DATA(lt) = valid_segments( ).
    DATA lv TYPE c LENGTH 200.
    lv+0(6) = '000010'. lv+11(15) = '0'. lv+26(3) = 'PCE'.
    lt[ 8 ]-sdata = lv.
    DATA(ls) = mo_cut->parse( is_control = control( )
                              it_segments = lt ).
    cl_abap_unit_assert=>assert_false( ls-is_valid ).
    cl_abap_unit_assert=>assert_true(
      has_code( it_findings = ls-findings
                iv_code = 'QUANTITY_NOT_POSITIVE' ) ).
  ENDMETHOD.

  METHOD non_numeric_quantity_blocks.
    DATA(lt) = valid_segments( ).
    DATA lv TYPE c LENGTH 200.
    lv+0(6) = '000010'. lv+11(15) = 'TWO'. lv+26(3) = 'PCE'.
    lt[ 8 ]-sdata = lv.
    DATA(ls) = mo_cut->parse( is_control = control( )
                              it_segments = lt ).
    cl_abap_unit_assert=>assert_false( ls-is_valid ).
    cl_abap_unit_assert=>assert_true(
      has_code( it_findings = ls-findings
                iv_code = 'QUANTITY_NOT_NUMERIC' ) ).
  ENDMETHOD.

  METHOD duplicate_item_blocks.
    DATA(lt) = valid_segments( ).
    DATA lv TYPE c LENGTH 200.
    lv+0(6) = '000010'. lv+11(15) = '5'. lv+26(3) = 'PCE'.
    lt[ 10 ]-sdata = lv.
    DATA(ls) = mo_cut->parse( is_control = control( )
                              it_segments = lt ).
    cl_abap_unit_assert=>assert_false( ls-is_valid ).
    cl_abap_unit_assert=>assert_true(
      has_code( it_findings = ls-findings
                iv_code = 'ITEM_DUPLICATED' ) ).
  ENDMETHOD.

  METHOD wrong_message_type_blocks.
    DATA(ls_control) = control( ).
    ls_control-mestyp = 'DESADV'.
    DATA(ls) = mo_cut->parse( is_control = ls_control
                              it_segments = valid_segments( ) ).
    cl_abap_unit_assert=>assert_false( ls-is_valid ).
    cl_abap_unit_assert=>assert_true(
      has_code( it_findings = ls-findings
                iv_code = 'WRONG_MESSAGE_TYPE' ) ).
  ENDMETHOD.

  METHOD outbound_direction_blocks.
    DATA(ls_control) = control( ).
    ls_control-direction = '1'.
    DATA(ls) = mo_cut->parse( is_control = ls_control
                              it_segments = valid_segments( ) ).
    cl_abap_unit_assert=>assert_false( ls-is_valid ).
    cl_abap_unit_assert=>assert_true(
      has_code( it_findings = ls-findings
                iv_code = 'WRONG_DIRECTION' ) ).
  ENDMETHOD.

  METHOD fingerprint_is_content_identity.
    DATA(ls_a) = mo_cut->parse( is_control = control( )
                                it_segments = valid_segments( ) ).
    DATA(ls_b) = mo_cut->parse( is_control = control( )
                                it_segments = valid_segments( ) ).
    cl_abap_unit_assert=>assert_equals(
      act = ls_a-fingerprint exp = ls_b-fingerprint ).

    DATA(lt) = valid_segments( ).
    DATA lv TYPE c LENGTH 200.
    lv+0(6) = '000010'. lv+11(15) = '3'. lv+26(3) = 'PCE'.
    lt[ 8 ]-sdata = lv.
    DATA(ls_c) = mo_cut->parse( is_control = control( )
                                it_segments = lt ).
    cl_abap_unit_assert=>assert_differs(
      act = ls_c-fingerprint exp = ls_a-fingerprint ).
  ENDMETHOD.
ENDCLASS.
