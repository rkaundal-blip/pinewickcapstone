@IsTest
private class ReturnStatusControllerTest {
    @IsTest
    static void returnsNoRowsWithoutOrderContext() {
        System.assertEquals(0, ReturnStatusController.getReturnStatuses(null).size());
    }

    @IsTest
    static void returnsNoRowsOrClearAccessError() {
        Test.startTest();
        try {
            List<ReturnStatusController.ReturnStatus> results =
                ReturnStatusController.getReturnStatuses(UserInfo.getUserId());
            System.assertEquals(0, results.size(), 'An order without accessible returns must render an empty state.');
        } catch (AuraHandledException error) {
            System.assertEquals(Label.ReturnStatusLoadError, error.getMessage());
        }
        Test.stopTest();
    }

    @IsTest
    static void mapsConfirmedAndUnconfirmedFieldsWithoutInventingValues() {
        String syntheticSuffix = '000000000000';
        Id returnOrderId = Id.valueOf(ReturnOrder.SObjectType.getDescribe().getKeyPrefix() + syntheticSuffix);
        Id lineItemId = Id.valueOf(ReturnOrderLineItem.SObjectType.getDescribe().getKeyPrefix() + syntheticSuffix);
        ReturnOrder returnOrder = new ReturnOrder(
            Id = returnOrderId,
            ERP_Return_Status__c = 'Received',
            ERP_Credit_Memo_Number__c = null,
            ERP_Credit_Memo_Amount__c = null
        );
        Return_Request__c request = new Return_Request__c(
            Return_Order__c = returnOrderId,
            RMA_Number__c = 'TEST-RMA'
        );
        ReturnOrderLineItem lineItem = new ReturnOrderLineItem(
            Id = lineItemId,
            ReturnOrderId = returnOrderId,
            QuantityReceived = 2
        );

        List<ReturnStatusController.ReturnStatus> results =
            ReturnStatusController.buildReturnStatuses(
                new List<ReturnOrder>{ returnOrder },
                new List<Return_Request__c>{ request },
                new List<ReturnOrderLineItem>{ lineItem }
            );

        System.assertEquals(1, results.size());
        System.assertEquals('Received', results[0].erpStatus);
        System.assertEquals('RMA_Issued', results[0].requestStatus);
        System.assertEquals('TEST-RMA', results[0].rmaNumber);
        System.assertEquals(null, results[0].creditMemoNumber, 'A missing memo number must stay blank.');
        System.assertEquals(null, results[0].creditMemoAmount, 'A missing memo amount must stay blank.');
        System.assertEquals(1, results[0].lines.size());
        System.assertEquals(2, results[0].lines[0].quantityReceived);
    }
}
