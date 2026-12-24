@IsTest
private class ReturnEligibilityControllerTest {
    @IsTest
    static void standardAndBlanketWindowsUseInclusiveBoundaries() {
        Date today = Date.today();
        System.assertEquals(true, policy(today.addDays(-30), 'Standard', 'CHM', 'Standard', 'New').eligible);
        System.assertEquals(false, policy(today.addDays(-31), 'Standard', 'CHM', 'Standard', 'New').eligible);
        System.assertEquals(true, policy(today.addDays(-90), 'Blanket', 'FST', 'Standard', 'New').eligible);
        System.assertEquals(false, policy(today.addDays(-91), 'Blanket', 'FST', 'Standard', 'New').eligible);
    }

    @IsTest
    static void datesAndWindowTypeFailClosed() {
        System.assertEquals(false, policy(null, 'Standard', 'FST', 'Standard', 'New').eligible);
        System.assertEquals(false, policy(Date.today().addDays(1), 'Standard', 'FST', 'Standard', 'New').eligible);
        System.assertEquals(false, policy(Date.today(), null, 'FST', 'Standard', 'New').eligible);
        System.assertEquals(false, policy(Date.today(), 'Unconfigured', 'FST', 'Standard', 'New').eligible);
    }

    @IsTest
    static void restrictedCategoriesAndUnmappedCodesFailClosed() {
        System.assertEquals(false, policy(Date.today(), 'Standard', 'CTL', 'Standard', 'New').eligible);
        System.assertEquals(false, policy(Date.today(), 'Standard', 'SPO', 'Standard', 'New').eligible);
        ReturnEligibilityController.EligibilityResult hose = policy(
            Date.today(), 'Standard', 'HOSE', 'Hose', 'New'
        );
        System.assertEquals(false, hose.eligible);
        System.assertEquals(System.Label.SR12_NotReturnable, hose.message);
        System.assertEquals(false, policy(Date.today(), 'Standard', null, 'Standard', 'New').eligible);
        System.assertEquals(false, policy(Date.today(), 'Standard', 'UNMAPPED', 'Safety Gear', 'New').eligible);
        System.assertEquals(false, policy(Date.today(), 'Standard', 'FST', null, 'New').eligible);
        System.assertEquals(false, policy(Date.today(), 'Standard', 'FST', 'Unsupported Category', 'New').eligible);
    }

    @IsTest
    static void conflictingPolicyAndProductCategoriesFailClosed() {
        ReturnEligibilityController.EligibilityResult conflict = policy(
            Date.today(), 'Standard', 'CTL', 'Hose', 'New'
        );
        System.assertEquals(false, conflict.eligible);
        System.assertEquals(System.Label.SR12_CategoryConflict, conflict.message);
    }

    @IsTest
    static void warrantyConditionsAreRoutedOutOfReturnReview() {
        ReturnEligibilityController.EligibilityResult openedSafetyGear = policy(
            Date.today(), 'Standard', 'FST', 'Safety Gear', 'Opened'
        );
        ReturnEligibilityController.EligibilityResult usedPowerTool = policy(
            Date.today(), 'Standard', 'PWR', 'Power Tool', 'Used'
        );
        System.assertEquals(false, openedSafetyGear.eligible);
        System.assertEquals(true, openedSafetyGear.warrantyRoute);
        System.assertEquals(false, usedPowerTool.eligible);
        System.assertEquals(true, usedPowerTool.warrantyRoute);
        System.assertEquals(false, policy(Date.today(), 'Standard', 'FST', 'Safety Gear', 'Unknown').eligible);
        System.assertEquals(false, policy(Date.today(), 'Standard', 'FST', 'Safety Gear', null).eligible);
    }

    @IsTest
    static void quantityValidationRejectsZeroNullAndExcess() {
        System.assertEquals(true, ReturnEligibilityController.isQuantityAllowed(1, 4));
        System.assertEquals(true, ReturnEligibilityController.isQuantityAllowed(4, 4));
        System.assertEquals(false, ReturnEligibilityController.isQuantityAllowed(0, 4));
        System.assertEquals(false, ReturnEligibilityController.isQuantityAllowed(5, 4));
        System.assertEquals(false, ReturnEligibilityController.isQuantityAllowed(null, 4));
        System.assertEquals(false, ReturnEligibilityController.isQuantityAllowed(1, null));
    }

    @IsTest
    static void endpointsUseLineDtoFixturesAndRevalidateQuantities() {
        Id orderSummaryId = Id.valueOf('1Os000000000001');
        Id firstLineId = Id.valueOf('10u000000000001');
        Id secondLineId = Id.valueOf('10u000000000002');
        ReturnEligibilityController.LineData first = makeLine(firstLineId, 1, 4);
        ReturnEligibilityController.LineData second = makeLine(secondLineId, 2, 2);
        ReturnEligibilityController.testOrderSummaryId = orderSummaryId;
        ReturnEligibilityController.testLines = new List<ReturnEligibilityController.LineData>{ first, second };

        List<ReturnEligibilityController.EligibilityResult> displayed =
            ReturnEligibilityController.getReturnableLines(orderSummaryId);
        System.assertEquals(2, displayed.size());
        System.assertEquals(firstLineId, displayed[0].orderItemSummaryId);
        System.assertEquals(secondLineId, displayed[1].orderItemSummaryId);
        System.assertEquals(1, displayed[0].requestedQuantity);

        ReturnEligibilityController.ReturnSelection overLimit = new ReturnEligibilityController.ReturnSelection();
        overLimit.orderItemSummaryId = firstLineId;
        overLimit.requestedQuantity = 5;
        overLimit.returnCondition = 'New';
        ReturnEligibilityController.ReturnSelection withinLimit = new ReturnEligibilityController.ReturnSelection();
        withinLimit.orderItemSummaryId = secondLineId;
        withinLimit.requestedQuantity = 2;
        withinLimit.returnCondition = 'New';

        List<ReturnEligibilityController.EligibilityResult> checked =
            ReturnEligibilityController.validateSelections(orderSummaryId,
                new List<ReturnEligibilityController.ReturnSelection>{ overLimit, withinLimit });
        System.assertEquals(2, checked.size());
        System.assertEquals(false, checked[0].selectionValid);
        System.assertEquals(true, checked[0].eligible);
        System.assertEquals(System.Label.SR12_QuantityExceeded, checked[0].message);
        System.assertEquals(true, checked[1].eligible);
        System.assertEquals(true, checked[1].selectionValid);
        System.assertEquals(secondLineId, checked[1].orderItemSummaryId);
    }

    @IsTest
    static void endpointsRejectInvalidDuplicateAndForeignSelections() {
        Id orderSummaryId = Id.valueOf('1Os000000000002');
        Id lineId = Id.valueOf('10u000000000003');
        ReturnEligibilityController.testOrderSummaryId = orderSummaryId;
        Id secondLineId = Id.valueOf('10u000000000005');
        ReturnEligibilityController.testLines = new List<ReturnEligibilityController.LineData>{
            makeLine(lineId, 3, 3), makeLine(secondLineId, 4, 3)
        };

        ReturnEligibilityController.ReturnSelection invalidQuantity = selection(lineId, null, 'New');
        ReturnEligibilityController.ReturnSelection invalidCondition = selection(secondLineId, 1, '');
        List<ReturnEligibilityController.EligibilityResult> invalid =
            ReturnEligibilityController.validateSelections(orderSummaryId,
                new List<ReturnEligibilityController.ReturnSelection>{ invalidQuantity, invalidCondition });
        System.assertEquals(System.Label.SR12_QuantityInvalid, invalid[0].message);
        System.assertEquals(System.Label.SR12_ConditionInvalid, invalid[1].message);

        List<ReturnEligibilityController.EligibilityResult> duplicates =
            ReturnEligibilityController.validateSelections(orderSummaryId,
                new List<ReturnEligibilityController.ReturnSelection>{
                    selection(lineId, 1, 'New'), selection(lineId, 2, 'New')
                });
        System.assertEquals(2, duplicates.size());
        System.assertEquals(System.Label.SR12_DuplicateLine, duplicates[0].message);
        System.assertEquals(System.Label.SR12_DuplicateLine, duplicates[1].message);

        ReturnEligibilityController.ReturnSelection foreign = selection(
            Id.valueOf('10u000000000004'), 1, 'New'
        );
        List<ReturnEligibilityController.EligibilityResult> foreignResult =
            ReturnEligibilityController.validateSelections(orderSummaryId,
                new List<ReturnEligibilityController.ReturnSelection>{ foreign });
        System.assertEquals(false, foreignResult[0].eligible);
        System.assertEquals(System.Label.SR12_LoadError, foreignResult[0].message);
        System.assertEquals(0, ReturnEligibilityController.validateSelections(orderSummaryId, null).size());
        System.assertEquals(0, ReturnEligibilityController.validateSelections(orderSummaryId,
            new List<ReturnEligibilityController.ReturnSelection>()).size());
    }

    @IsTest
    static void unverifiedCategoryMappingBlocksOtherwiseEligibleLine() {
        ReturnEligibilityController.verifiedCategoryMappingsForTest = new Map<String, String>();
        ReturnEligibilityController.EligibilityResult result = ReturnEligibilityController.evaluatePolicy(
            Date.today(), 'Standard', 'CHM', 'Standard', 'New'
        );
        System.assertEquals(false, result.eligible);
        System.assertEquals(System.Label.ReturnRequestEligibilityMappingUnverified, result.message);
    }

    @IsTest
    static void unverifiedCustomMetadataMappingBlocksProductionPath() {
        ReturnEligibilityController.verifiedCategoryMappingsForTest = null;
        ReturnEligibilityController.EligibilityResult result = ReturnEligibilityController.evaluatePolicy(
            Date.today(), 'Standard', 'CHM', 'Standard', 'New'
        );
        System.assertEquals(false, result.eligible);
        System.assertEquals(System.Label.ReturnRequestEligibilityMappingUnverified, result.message);
    }

    private static ReturnEligibilityController.EligibilityResult policy(
        Date shipDate, String windowType, String code, String category, String condition
    ) {
        ReturnEligibilityController.verifiedCategoryMappingsForTest = new Map<String, String>{
            'CHM' => 'Standard',
            'CTL' => 'Cut to Length',
            'FST' => 'Standard',
            'HOSE' => 'Hose',
            'PWR' => 'Power Tool',
            'SPO' => 'Special Order'
        };
        return ReturnEligibilityController.evaluatePolicy(shipDate, windowType, code, category, condition);
    }

    private static ReturnEligibilityController.ReturnSelection selection(Id lineId, Decimal quantity, String condition) {
        ReturnEligibilityController.ReturnSelection value = new ReturnEligibilityController.ReturnSelection();
        value.orderItemSummaryId = lineId;
        value.requestedQuantity = quantity;
        value.returnCondition = condition;
        return value;
    }

    private static ReturnEligibilityController.LineData makeLine(Id lineId, Integer lineNumber, Decimal available) {
        ReturnEligibilityController.verifiedCategoryMappingsForTest = new Map<String, String>{'CHM' => 'Standard'};
        ReturnEligibilityController.LineData line = new ReturnEligibilityController.LineData();
        line.orderItemSummaryId = lineId;
        line.lineNumber = lineNumber;
        line.productName = 'Aerosol lubricant';
        line.sku = 'CHM-001';
        line.shipDate = Date.today();
        line.availableQuantity = available;
        line.categoryCode = 'CHM';
        line.productCategory = 'Standard';
        line.returnWindowType = 'Standard';
        return line;
    }
}
