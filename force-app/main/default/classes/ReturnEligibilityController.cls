public with sharing class ReturnEligibilityController {
    @TestVisible
    private static List<LineData> testLines;
    @TestVisible
    private static Id testOrderSummaryId;
    @TestVisible
    private static Map<String, String> verifiedCategoryMappingsForTest;

    @AuraEnabled(cacheable=true)
    public static List<EligibilityResult> getReturnableLines(Id orderSummaryId) {
        if (orderSummaryId == null) {
            throw new AuraHandledException(System.Label.SR12_NoOrder);
        }
        try {
            List<EligibilityResult> results = new List<EligibilityResult>();
            for (LineData line : selectLines(orderSummaryId, null)) {
                Decimal defaultQuantity = line.availableQuantity == null || line.availableQuantity <= 0
                    ? null
                    : (line.availableQuantity < 1 ? line.availableQuantity : 1);
                results.add(toResult(line, 'New', defaultQuantity));
            }
            return results;
        } catch (Exception ex) {
            throw new AuraHandledException(System.Label.SR12_LoadError);
        }
    }

    @AuraEnabled
    public static List<EligibilityResult> validateSelections(
        Id orderSummaryId,
        List<ReturnSelection> selections
    ) {
        if (orderSummaryId == null || selections == null || selections.isEmpty()) {
            return new List<EligibilityResult>();
        }

        Set<Id> lineIds = new Set<Id>();
        Set<Id> duplicateLineIds = new Set<Id>();
        for (ReturnSelection selection : selections) {
            if (selection != null && selection.orderItemSummaryId != null
                && !lineIds.add(selection.orderItemSummaryId)) {
                duplicateLineIds.add(selection.orderItemSummaryId);
            }
        }
        if (lineIds.isEmpty()) {
            List<EligibilityResult> rejected = new List<EligibilityResult>();
            for (ReturnSelection selection : selections) {
                rejected.add(rejectedSelection(null, System.Label.SR12_UnknownCategory));
            }
            return rejected;
        }

        try {
            Map<Id, LineData> linesById = new Map<Id, LineData>();
            for (LineData line : selectLines(orderSummaryId, lineIds)) {
                linesById.put(line.orderItemSummaryId, line);
            }

            List<EligibilityResult> results = new List<EligibilityResult>();
            for (ReturnSelection selection : selections) {
                if (selection == null || selection.orderItemSummaryId == null) {
                    results.add(rejectedSelection(null, System.Label.SR12_UnknownCategory));
                    continue;
                }
                if (duplicateLineIds.contains(selection.orderItemSummaryId)) {
                    results.add(rejectedSelection(selection.orderItemSummaryId, System.Label.SR12_DuplicateLine));
                    continue;
                }
                if (!isConditionSupported(selection.returnCondition)) {
                    results.add(rejectedSelection(selection.orderItemSummaryId, System.Label.SR12_ConditionInvalid));
                    continue;
                }
                LineData line = linesById.get(selection.orderItemSummaryId);
                if (line == null) {
                    // Do not distinguish an inaccessible line from one outside this order.
                    results.add(rejectedSelection(selection.orderItemSummaryId, System.Label.SR12_LoadError));
                    continue;
                }
                results.add(toResult(line, selection.returnCondition, selection.requestedQuantity));
            }
            return results;
        } catch (Exception ex) {
            throw new AuraHandledException(System.Label.SR12_LoadError);
        }
    }

    private static List<LineData> selectLines(Id orderSummaryId, Set<Id> lineIds) {
        List<LineData> lines = new List<LineData>();
        if (Test.isRunningTest() && testLines != null) {
            if (testOrderSummaryId != orderSummaryId) {
                return lines;
            }
            for (LineData line : testLines) {
                if (line != null && (lineIds == null || lineIds.contains(line.orderItemSummaryId))) {
                    lines.add(line);
                }
            }
            return lines;
        }

        List<OrderItemSummary> records;
        if (lineIds == null) {
            records = [
                SELECT Id, LineNumber, ProductCode, StockKeepingUnit,
                    QuantityAvailableToReturn, Ship_Date__c, Category_Code__c,
                    Product2.Name, Product2.Return_Eligibility_Category__c,
                    OrderSummary.Return_Window_Type__c
                FROM OrderItemSummary
                WHERE OrderSummaryId = :orderSummaryId
                    AND TypeCode = 'Product'
                WITH USER_MODE
                ORDER BY LineNumber
            ];
        } else {
            records = [
                SELECT Id, LineNumber, ProductCode, StockKeepingUnit,
                    QuantityAvailableToReturn, Ship_Date__c, Category_Code__c,
                    Product2.Name, Product2.Return_Eligibility_Category__c,
                    OrderSummary.Return_Window_Type__c
                FROM OrderItemSummary
                WHERE OrderSummaryId = :orderSummaryId
                    AND Id IN :lineIds
                    AND TypeCode = 'Product'
                WITH USER_MODE
            ];
        }
        for (OrderItemSummary record : records) {
            lines.add(fromRecord(record));
        }
        return lines;
    }

    private static LineData fromRecord(OrderItemSummary record) {
        LineData line = new LineData();
        line.orderItemSummaryId = record.Id;
        line.lineNumber = record.LineNumber;
        line.productName = record.Product2 == null ? null : record.Product2.Name;
        line.sku = String.isBlank(record.StockKeepingUnit) ? record.ProductCode : record.StockKeepingUnit;
        line.shipDate = record.Ship_Date__c;
        line.availableQuantity = record.QuantityAvailableToReturn;
        line.categoryCode = record.Category_Code__c;
        line.productCategory = record.Product2 == null ? null : record.Product2.Return_Eligibility_Category__c;
        line.returnWindowType = record.OrderSummary == null ? null : record.OrderSummary.Return_Window_Type__c;
        return line;
    }

    private static EligibilityResult toResult(LineData line, String returnCondition, Decimal requestedQuantity) {
        EligibilityResult result = evaluatePolicy(
            line.shipDate,
            line.returnWindowType,
            line.categoryCode,
            line.productCategory,
            returnCondition
        );
        result.orderItemSummaryId = line.orderItemSummaryId;
        result.lineNumber = line.lineNumber;
        result.productName = line.productName;
        result.sku = line.sku;
        result.shipDate = line.shipDate;
        result.availableQuantity = line.availableQuantity == null ? 0 : line.availableQuantity;
        result.requestedQuantity = requestedQuantity;

        if (result.eligible && result.availableQuantity <= 0) {
            result.eligible = false;
            result.selectionValid = false;
            result.message = System.Label.SR12_NoQuantity;
        } else if (result.eligible && (requestedQuantity == null || requestedQuantity <= 0)) {
            result.selectionValid = false;
            result.message = System.Label.SR12_QuantityInvalid;
        } else if (result.eligible && !isQuantityAllowed(requestedQuantity, result.availableQuantity)) {
            result.selectionValid = false;
            result.message = System.Label.SR12_QuantityExceeded;
        }
        return result;
    }

    public static EligibilityResult evaluatePolicy(
        Date shipDate,
        String returnWindowType,
        String categoryCode,
        String productCategory,
        String returnCondition
    ) {
        EligibilityResult result = new EligibilityResult();
        result.eligible = false;
        result.selectionValid = false;
        result.warrantyRoute = false;

        if (!isConditionSupported(returnCondition)) {
            result.message = System.Label.SR12_ConditionInvalid;
            return result;
        }
        result.returnCondition = returnCondition.trim();

        String category = resolveCategory(categoryCode, productCategory, result);
        if (String.isBlank(category)) {
            return result;
        }
        result.eligibilityCategory = category;

        if (category == 'Cut to Length' || category == 'Hose' || category == 'Special Order') {
            result.message = System.Label.SR12_NotReturnable;
            return result;
        }
        if ((category == 'Safety Gear' && result.returnCondition == 'Opened')
            || (category == 'Power Tool' && result.returnCondition == 'Used')) {
            result.warrantyRoute = true;
            result.message = System.Label.SR12_WarrantyRoute;
            return result;
        }

        Integer windowDays = getWindowDays(returnWindowType);
        if (windowDays == null) {
            result.message = System.Label.SR12_UnknownWindow;
            return result;
        }
        if (shipDate == null) {
            result.message = System.Label.SR12_MissingShipDate;
            return result;
        }
        if (shipDate > Date.today()) {
            result.message = System.Label.SR12_FutureShipDate;
            return result;
        }
        if (shipDate.daysBetween(Date.today()) > windowDays) {
            result.message = System.Label.SR12_OutsideWindow;
            return result;
        }

        result.eligible = true;
        result.selectionValid = true;
        result.windowDays = windowDays;
        result.message = returnWindowType == 'Standard'
            ? System.Label.SR12_StandardWindow
            : System.Label.SR12_BlanketWindow;
        return result;
    }

    public static Boolean isQuantityAllowed(Decimal requestedQuantity, Decimal availableQuantity) {
        return requestedQuantity != null
            && availableQuantity != null
            && requestedQuantity > 0
            && availableQuantity > 0
            && requestedQuantity <= availableQuantity;
    }

    private static Boolean isConditionSupported(String condition) {
        return condition == 'New' || condition == 'Opened' || condition == 'Used';
    }

    private static Integer getWindowDays(String returnWindowType) {
        if (returnWindowType == 'Standard') {
            return 30;
        }
        if (returnWindowType == 'Blanket') {
            return 90;
        }
        return null;
    }

    private static String resolveCategory(
        String categoryCode,
        String productCategory,
        EligibilityResult result
    ) {
        String normalizedProductCategory = normalizeProductCategory(productCategory);
        if (String.isBlank(productCategory)) {
            result.message = System.Label.SR12_UnknownCategory;
            return null;
        }
        if (normalizedProductCategory == null) {
            result.message = System.Label.SR12_CategoryConflict;
            return null;
        }
        if (String.isBlank(categoryCode)) {
            result.message = System.Label.ReturnRequestEligibilityMappingUnverified;
            return null;
        }

        String code = categoryCode.trim().toUpperCase();
        String codeCategory;
        if (Test.isRunningTest() && verifiedCategoryMappingsForTest != null) {
            if (!verifiedCategoryMappingsForTest.containsKey(code)) {
                result.message = System.Label.ReturnRequestEligibilityMappingUnverified;
                return null;
            }
            codeCategory = normalizeProductCategory(verifiedCategoryMappingsForTest.get(code));
        } else {
            Return_Category_Mapping__mdt mapping = Return_Category_Mapping__mdt.getInstance(code);
            if (mapping == null || mapping.Mapping_Verified__c != true) {
                result.message = System.Label.ReturnRequestEligibilityMappingUnverified;
                return null;
            }
            codeCategory = normalizeProductCategory(mapping.Eligibility_Category__c);
        }
        if (codeCategory == null) {
            result.message = System.Label.SR12_UnknownCategory;
            return null;
        }
        if (normalizedProductCategory == null || normalizedProductCategory == codeCategory) {
            return codeCategory;
        }
        if (codeCategory == 'Standard') {
            return normalizedProductCategory;
        }
        if (normalizedProductCategory == 'Standard') {
            return codeCategory;
        }
        result.message = System.Label.SR12_CategoryConflict;
        return null;
    }

    private static String normalizeProductCategory(String category) {
        if (String.isBlank(category)) {
            return null;
        }
        for (String allowedCategory : new List<String>{
            'Standard', 'Cut to Length', 'Hose', 'Special Order', 'Safety Gear', 'Power Tool'
        }) {
            if (allowedCategory.equalsIgnoreCase(category.trim())) {
                return allowedCategory;
            }
        }
        return null;
    }

    private static EligibilityResult rejectedSelection(Id lineId, String message) {
        EligibilityResult result = new EligibilityResult();
        result.orderItemSummaryId = lineId;
        result.eligible = false;
        result.selectionValid = false;
        result.warrantyRoute = false;
        result.message = message;
        return result;
    }

    public class LineData {
        public Id orderItemSummaryId { get; set; }
        public Integer lineNumber { get; set; }
        public String productName { get; set; }
        public String sku { get; set; }
        public Date shipDate { get; set; }
        public Decimal availableQuantity { get; set; }
        public String categoryCode { get; set; }
        public String productCategory { get; set; }
        public String returnWindowType { get; set; }
    }

    public class ReturnSelection {
        @AuraEnabled public Id orderItemSummaryId { get; set; }
        @AuraEnabled public Decimal requestedQuantity { get; set; }
        @AuraEnabled public String returnCondition { get; set; }
    }

    public class EligibilityResult {
        @AuraEnabled public Id orderItemSummaryId { get; set; }
        @AuraEnabled public Integer lineNumber { get; set; }
        @AuraEnabled public String productName { get; set; }
        @AuraEnabled public String sku { get; set; }
        @AuraEnabled public Date shipDate { get; set; }
        @AuraEnabled public Decimal availableQuantity { get; set; }
        @AuraEnabled public Decimal requestedQuantity { get; set; }
        @AuraEnabled public String returnCondition { get; set; }
        @AuraEnabled public String eligibilityCategory { get; set; }
        @AuraEnabled public Integer windowDays { get; set; }
        @AuraEnabled public Boolean eligible { get; set; }
        @AuraEnabled public Boolean selectionValid { get; set; }
        @AuraEnabled public Boolean warrantyRoute { get; set; }
        @AuraEnabled public String message { get; set; }
    }
}
