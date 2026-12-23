public with sharing class ReturnStatusController {
    @AuraEnabled(cacheable=true)
    public static List<ReturnStatus> getReturnStatuses(Id orderSummaryId) {
        if (orderSummaryId == null) {
            return new List<ReturnStatus>();
        }

        try {
            List<ReturnOrder> returnOrders = [
                SELECT Id, ReturnOrderNumber, OrderSummaryId,
                       ERP_Return_Status__c, ERP_Credit_Memo_Number__c,
                       ERP_Credit_Memo_Amount__c, ERP_Status_Synced_At__c
                FROM ReturnOrder
                WHERE OrderSummaryId = :orderSummaryId
                WITH USER_MODE
                ORDER BY CreatedDate DESC
            ];
            if (returnOrders.isEmpty()) {
                return new List<ReturnStatus>();
            }

            Set<Id> returnOrderIds = new Set<Id>();
            for (ReturnOrder returnOrder : returnOrders) {
                returnOrderIds.add(returnOrder.Id);
            }

            List<Return_Request__c> requests = [
                SELECT Return_Order__c, RMA_Number__c, Submitted_At__c, RMA_Issued_At__c
                FROM Return_Request__c
                WHERE Return_Order__c IN :returnOrderIds
                WITH USER_MODE
                ORDER BY Submitted_At__c DESC
            ];
            List<ReturnOrderLineItem> lineItems = [
                SELECT Id, ReturnOrderId, QuantityReceived
                FROM ReturnOrderLineItem
                WHERE ReturnOrderId IN :returnOrderIds
                WITH USER_MODE
                ORDER BY ReturnOrderId, Id
            ];
            return buildReturnStatuses(returnOrders, requests, lineItems);
        } catch (QueryException queryException) {
            AuraHandledException handledException = new AuraHandledException(Label.ReturnStatusLoadError);
            handledException.setMessage(Label.ReturnStatusLoadError);
            throw handledException;
        }
    }

    @TestVisible
    private static List<ReturnStatus> buildReturnStatuses(
        List<ReturnOrder> returnOrders,
        List<Return_Request__c> requests,
        List<ReturnOrderLineItem> lineItems
    ) {
        Map<Id, Return_Request__c> requestByReturnOrderId = new Map<Id, Return_Request__c>();
        for (Return_Request__c request : requests) {
            if (request.Return_Order__c != null && !requestByReturnOrderId.containsKey(request.Return_Order__c)) {
                requestByReturnOrderId.put(request.Return_Order__c, request);
            }
        }

        Map<Id, List<ReturnOrderLineItem>> linesByReturnOrderId = new Map<Id, List<ReturnOrderLineItem>>();
        for (ReturnOrderLineItem lineItem : lineItems) {
            if (lineItem.ReturnOrderId == null) {
                continue;
            }
            if (!linesByReturnOrderId.containsKey(lineItem.ReturnOrderId)) {
                linesByReturnOrderId.put(lineItem.ReturnOrderId, new List<ReturnOrderLineItem>());
            }
            linesByReturnOrderId.get(lineItem.ReturnOrderId).add(lineItem);
        }

        List<ReturnStatus> results = new List<ReturnStatus>();
        for (ReturnOrder returnOrder : returnOrders) {
            Return_Request__c request = requestByReturnOrderId.get(returnOrder.Id);
            ReturnStatus result = new ReturnStatus();
            result.returnOrderId = returnOrder.Id;
            result.returnOrderNumber = returnOrder.ReturnOrderNumber;
            result.erpStatus = returnOrder.ERP_Return_Status__c;
            result.creditMemoNumber = returnOrder.ERP_Credit_Memo_Number__c;
            result.creditMemoAmount = returnOrder.ERP_Credit_Memo_Amount__c;
            result.statusSyncedAt = returnOrder.ERP_Status_Synced_At__c;
            result.requestStatus = request == null
                ? null
                : (String.isNotBlank(request.RMA_Number__c) || request.RMA_Issued_At__c != null ? 'RMA_Issued' : 'Pending');
            result.rmaNumber = request == null ? null : request.RMA_Number__c;
            result.submittedAt = request == null ? null : request.Submitted_At__c;
            result.rmaIssuedAt = request == null ? null : request.RMA_Issued_At__c;
            result.lines = new List<ReturnLineStatus>();

            List<ReturnOrderLineItem> returnLines = linesByReturnOrderId.get(returnOrder.Id);
            if (returnLines != null) {
                Integer lineIndex = 1;
                for (ReturnOrderLineItem lineItem : returnLines) {
                    ReturnLineStatus line = new ReturnLineStatus();
                    line.lineId = lineItem.Id;
                    line.lineNumber = String.valueOf(lineIndex++);
                    line.quantityReceived = lineItem.QuantityReceived;
                    result.lines.add(line);
                }
            }
            results.add(result);
        }
        return results;
    }

    public class ReturnStatus {
        @AuraEnabled public Id returnOrderId { get; set; }
        @AuraEnabled public String returnOrderNumber { get; set; }
        @AuraEnabled public String requestStatus { get; set; }
        @AuraEnabled public String erpStatus { get; set; }
        @AuraEnabled public String rmaNumber { get; set; }
        @AuraEnabled public Datetime submittedAt { get; set; }
        @AuraEnabled public Datetime rmaIssuedAt { get; set; }
        @AuraEnabled public Datetime statusSyncedAt { get; set; }
        @AuraEnabled public String creditMemoNumber { get; set; }
        @AuraEnabled public Decimal creditMemoAmount { get; set; }
        @AuraEnabled public List<ReturnLineStatus> lines { get; set; }
    }

    public class ReturnLineStatus {
        @AuraEnabled public Id lineId { get; set; }
        @AuraEnabled public String lineNumber { get; set; }
        @AuraEnabled public Decimal quantityReceived { get; set; }
    }
}
