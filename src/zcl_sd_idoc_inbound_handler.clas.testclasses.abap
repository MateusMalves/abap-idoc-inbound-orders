*&---------------------------------------------------------------------*
*& ABAP Unit tests for ZCL_SD_IDOC_INBOUND_HANDLER.
*& Fake store and fake creator prove the idempotency and
*& status decisions: the creator call counter is the point
*& of most tests, because "created exactly once" is the
*& whole contract. Not executed in this environment (no
*& SAP system) - see README.
*&---------------------------------------------------------------------*
CLASS lcl_fake_store DEFINITION FINAL FOR TESTING.
  PUBLIC SECTION.
    INTERFACES zif_sd_idoc_order_store.
    DATA mv_state TYPE string
      VALUE zif_sd_idoc_order_store=>co_not_found.
    DATA mv_order_number TYPE string VALUE '0000004711'.
    DATA mv_calls TYPE i.
ENDCLASS.

CLASS lcl_fake_store IMPLEMENTATION.
  METHOD zif_sd_idoc_order_store~find_existing.
    mv_calls = mv_calls + 1.
    rs_existing-state = mv_state.
    rs_existing-order_number = mv_order_number.
  ENDMETHOD.
ENDCLASS.


CLASS lcl_fake_creator DEFINITION FINAL FOR TESTING.
  PUBLIC SECTION.
    INTERFACES zif_sd_idoc_order_creator.
    DATA mv_success TYPE abap_bool VALUE abap_true.
    DATA mv_order_number TYPE string VALUE '0000004712'.
    DATA mv_calls TYPE i.
ENDCLASS.

CLASS lcl_fake_creator IMPLEMENTATION.
  METHOD zif_sd_idoc_order_creator~create_order.
    mv_calls = mv_calls + 1.
    rs_result-success = mv_success.
    IF mv_success = abap_true.
      rs_result-order_number = mv_order_number.
    ELSE.
      APPEND 'E V1 123: material blocked' TO rs_result-messages.
    ENDIF.
  ENDMETHOD.
ENDCLASS.


CLASS ltcl_idoc_handler DEFINITION FINAL FOR TESTING
  DURATION SHORT
  RISK LEVEL HARMLESS.

  PRIVATE SECTION.
    DATA mo_store   TYPE REF TO lcl_fake_store.
    DATA mo_creator TYPE REF TO lcl_fake_creator.
    DATA mo_cut     TYPE REF TO zcl_sd_idoc_inbound_handler.

    METHODS setup.
    METHODS new_order_posts_53 FOR TESTING.
    METHODS same_content_is_duplicate_53 FOR TESTING.
    METHODS unknown_existing_is_duplicate_53 FOR TESTING.
    METHODS different_content_is_51 FOR TESTING.
    METHODS parse_error_never_reaches_store FOR TESTING.
    METHODS missing_external_ref_is_51 FOR TESTING.
    METHODS creator_failure_is_51 FOR TESTING.
    METHODS creator_success_without_number_is_51 FOR TESTING.

    METHODS control
      RETURNING
        VALUE(rs_control)
          TYPE zcl_sd_idoc_orders_parser=>ty_control.
    METHODS segments
      IMPORTING
        iv_with_ref      TYPE abap_bool DEFAULT abap_true
      RETURNING
        VALUE(rt_segments)
          TYPE zcl_sd_idoc_orders_parser=>ty_segments.
ENDCLASS.


CLASS ltcl_idoc_handler IMPLEMENTATION.

  METHOD setup.
    mo_store = NEW #( ).
    mo_creator = NEW #( ).
    mo_cut = NEW #( io_store = mo_store
                    io_creator = mo_creator ).
  ENDMETHOD.

  METHOD control.
    rs_control = VALUE #( docnum = '0000000000001234'
                          status = '64'
                          direction = '2'
                          mestyp = 'ORDERS'
                          idoctp = 'ORDERS05'
                          sndprn = 'PARTNER01'
                          sndprt = 'KU' ).
  ENDMETHOD.

  METHOD segments.
    DATA lv TYPE c LENGTH 200.

    lv+4(3) = 'EUR'.
    APPEND VALUE #( segnum = 1 segnam = 'E1EDK01' sdata = lv )
      TO rt_segments.

    IF iv_with_ref = abap_true.
      CLEAR lv.
      lv+0(3) = '001'. lv+3(35) = 'PO-2027-0001'.
      lv+38(8) = '20270101'.
      APPEND VALUE #( segnum = 2 psgnum = 1
                      segnam = 'E1EDK02' sdata = lv )
        TO rt_segments.
    ENDIF.

    CLEAR lv. lv+0(3) = 'AG'. lv+3(17) = '1000123'.
    APPEND VALUE #( segnum = 3 psgnum = 1
                    segnam = 'E1EDKA1' sdata = lv )
      TO rt_segments.
    CLEAR lv. lv+0(3) = 'WE'. lv+3(17) = '1000456'.
    APPEND VALUE #( segnum = 4 psgnum = 1
                    segnam = 'E1EDKA1' sdata = lv )
      TO rt_segments.

    CLEAR lv. lv+0(6) = '000010'. lv+11(15) = '2'.
    lv+26(3) = 'PCE'.
    APPEND VALUE #( segnum = 5 psgnum = 1
                    segnam = 'E1EDP01' sdata = lv )
      TO rt_segments.
    CLEAR lv. lv+0(3) = '003'. lv+3(35) = 'MAT-100'.
    APPEND VALUE #( segnum = 6 psgnum = 5
                    segnam = 'E1EDP19' sdata = lv )
      TO rt_segments.
  ENDMETHOD.

  METHOD new_order_posts_53.
    DATA(ls) = mo_cut->process( is_control = control( )
                                it_segments = segments( ) ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-idoc_status exp = '53' ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-order_number exp = '0000004712' ).
    cl_abap_unit_assert=>assert_false( ls-duplicate ).
    cl_abap_unit_assert=>assert_equals(
      act = mo_creator->mv_calls exp = 1 ).
  ENDMETHOD.

  METHOD same_content_is_duplicate_53.
    mo_store->mv_state = zif_sd_idoc_order_store=>co_same.
    DATA(ls) = mo_cut->process( is_control = control( )
                                it_segments = segments( ) ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-idoc_status exp = '53' ).
    cl_abap_unit_assert=>assert_true( ls-duplicate ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-order_number exp = '0000004711' ).
    cl_abap_unit_assert=>assert_equals(
      act = mo_creator->mv_calls exp = 0 ).
  ENDMETHOD.

  METHOD unknown_existing_is_duplicate_53.
    mo_store->mv_state = zif_sd_idoc_order_store=>co_unknown.
    DATA(ls) = mo_cut->process( is_control = control( )
                                it_segments = segments( ) ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-idoc_status exp = '53' ).
    cl_abap_unit_assert=>assert_true( ls-duplicate ).
    cl_abap_unit_assert=>assert_equals(
      act = mo_creator->mv_calls exp = 0 ).
  ENDMETHOD.

  METHOD different_content_is_51.
    mo_store->mv_state = zif_sd_idoc_order_store=>co_different.
    DATA(ls) = mo_cut->process( is_control = control( )
                                it_segments = segments( ) ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-idoc_status exp = '51' ).
    cl_abap_unit_assert=>assert_equals(
      act = mo_creator->mv_calls exp = 0 ).
  ENDMETHOD.

  METHOD parse_error_never_reaches_store.
    DATA(ls) = mo_cut->process( is_control = control( )
                                it_segments = VALUE #( ) ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-idoc_status exp = '51' ).
    cl_abap_unit_assert=>assert_equals(
      act = mo_store->mv_calls exp = 0 ).
    cl_abap_unit_assert=>assert_equals(
      act = mo_creator->mv_calls exp = 0 ).
  ENDMETHOD.

  METHOD missing_external_ref_is_51.
    DATA(ls) = mo_cut->process(
      is_control = control( )
      it_segments = segments( iv_with_ref = abap_false ) ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-idoc_status exp = '51' ).
    cl_abap_unit_assert=>assert_equals(
      act = mo_creator->mv_calls exp = 0 ).
  ENDMETHOD.

  METHOD creator_failure_is_51.
    mo_creator->mv_success = abap_false.
    DATA(ls) = mo_cut->process( is_control = control( )
                                it_segments = segments( ) ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-idoc_status exp = '51' ).
    cl_abap_unit_assert=>assert_equals(
      act = mo_creator->mv_calls exp = 1 ).
  ENDMETHOD.

  METHOD creator_success_without_number_is_51.
    mo_creator->mv_order_number = ''.
    DATA(ls) = mo_cut->process( is_control = control( )
                                it_segments = segments( ) ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-idoc_status exp = '51' ).
  ENDMETHOD.
ENDCLASS.
