*&---------------------------------------------------------------------*
*& ABAP Unit tests for ZCL_SD_IDOC_STATUS_POLICY.
*& The classification table and the retry budget, proven
*& without EDIDC/EDIDS. Not executed in this environment
*& (no SAP system) - see README.
*&---------------------------------------------------------------------*
CLASS ltcl_idoc_status_policy DEFINITION FINAL FOR TESTING
  DURATION SHORT
  RISK LEVEL HARMLESS.

  PRIVATE SECTION.
    DATA mo_cut TYPE REF TO zcl_sd_idoc_status_policy.

    METHODS setup.
    METHODS inbound_posted_is_done FOR TESTING.
    METHODS inbound_ready_is_wait FOR TESTING.
    METHODS inbound_app_error_is_fix_first FOR TESTING.
    METHODS inbound_partner_error_is_fix_first FOR TESTING.
    METHODS inbound_no_further_is_manual FOR TESTING.
    METHODS outbound_dispatch_ok_is_done FOR TESTING.
    METHODS outbound_port_error_reprocesses FOR TESTING.
    METHODS outbound_syntax_is_fix_first FOR TESTING.
    METHODS unknown_status_is_unknown FOR TESTING.
    METHODS retry_budget_escalates FOR TESTING.
    METHODS attempts_counted_from_history FOR TESTING.
ENDCLASS.


CLASS ltcl_idoc_status_policy IMPLEMENTATION.

  METHOD setup.
    mo_cut = NEW #( ).
  ENDMETHOD.

  METHOD inbound_posted_is_done.
    DATA(ls) = mo_cut->classify( iv_status = '53'
                                 iv_direction = '2' ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-category
      exp = zcl_sd_idoc_status_policy=>co_category_done ).
    cl_abap_unit_assert=>assert_false( ls-reprocessable ).
  ENDMETHOD.

  METHOD inbound_ready_is_wait.
    DATA(ls) = mo_cut->classify( iv_status = '64'
                                 iv_direction = '2' ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-category
      exp = zcl_sd_idoc_status_policy=>co_category_wait ).
  ENDMETHOD.

  METHOD inbound_app_error_is_fix_first.
    DATA(ls) = mo_cut->classify( iv_status = '51'
                                 iv_direction = '2' ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-category
      exp = zcl_sd_idoc_status_policy=>co_category_fix_first ).
    " Not reprocessable as-is: the fix is a human statement.
    cl_abap_unit_assert=>assert_false( ls-reprocessable ).
  ENDMETHOD.

  METHOD inbound_partner_error_is_fix_first.
    DATA(ls) = mo_cut->classify( iv_status = '56'
                                 iv_direction = '2' ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-category
      exp = zcl_sd_idoc_status_policy=>co_category_fix_first ).
  ENDMETHOD.

  METHOD inbound_no_further_is_manual.
    DATA(ls) = mo_cut->classify( iv_status = '68'
                                 iv_direction = '2' ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-category
      exp = zcl_sd_idoc_status_policy=>co_category_manual ).
  ENDMETHOD.

  METHOD outbound_dispatch_ok_is_done.
    DATA(ls) = mo_cut->classify( iv_status = '03'
                                 iv_direction = '1' ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-category
      exp = zcl_sd_idoc_status_policy=>co_category_done ).
  ENDMETHOD.

  METHOD outbound_port_error_reprocesses.
    DATA(ls) = mo_cut->classify( iv_status = '02'
                                 iv_direction = '1' ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-category
      exp = zcl_sd_idoc_status_policy=>co_category_reprocess ).
    cl_abap_unit_assert=>assert_true( ls-reprocessable ).
  ENDMETHOD.

  METHOD outbound_syntax_is_fix_first.
    DATA(ls) = mo_cut->classify( iv_status = '26'
                                 iv_direction = '1' ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-category
      exp = zcl_sd_idoc_status_policy=>co_category_fix_first ).
  ENDMETHOD.

  METHOD unknown_status_is_unknown.
    DATA(ls) = mo_cut->classify( iv_status = '99'
                                 iv_direction = '2' ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-category
      exp = zcl_sd_idoc_status_policy=>co_category_unknown ).
    cl_abap_unit_assert=>assert_false( ls-reprocessable ).
  ENDMETHOD.

  METHOD retry_budget_escalates.
    DATA(ls) = mo_cut->classify( iv_status = '02'
                                 iv_direction = '1'
                                 iv_attempts = 5
                                 iv_max_attempts = 5 ).
    cl_abap_unit_assert=>assert_equals(
      act = ls-category
      exp = zcl_sd_idoc_status_policy=>co_category_manual ).
    cl_abap_unit_assert=>assert_true( ls-escalate ).
    cl_abap_unit_assert=>assert_false( ls-reprocessable ).

    DATA(ls_ok) = mo_cut->classify( iv_status = '02'
                                    iv_direction = '1'
                                    iv_attempts = 4
                                    iv_max_attempts = 5 ).
    cl_abap_unit_assert=>assert_true( ls_ok-reprocessable ).
  ENDMETHOD.

  METHOD attempts_counted_from_history.
    DATA lt_history TYPE zcl_sd_idoc_status_policy=>ty_status_history.
    lt_history = VALUE #(
      ( status = '64' )
      ( status = '51' )
      ( status = '51' )
      ( status = '53' ) ).
    cl_abap_unit_assert=>assert_equals(
      act = mo_cut->count_attempts( it_history = lt_history
                                    iv_direction = '2' )
      exp = 2 ).

    lt_history = VALUE #(
      ( status = '30' )
      ( status = '02' )
      ( status = '02' )
      ( status = '11' )
      ( status = '03' ) ).
    cl_abap_unit_assert=>assert_equals(
      act = mo_cut->count_attempts( it_history = lt_history
                                    iv_direction = '1' )
      exp = 3 ).
  ENDMETHOD.
ENDCLASS.
