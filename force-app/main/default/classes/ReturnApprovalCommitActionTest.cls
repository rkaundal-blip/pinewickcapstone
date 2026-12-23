@IsTest
private with sharing class ReturnApprovalCommitActionTest {
    @TestSetup
    static void createApprovalData() {
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        PermissionSet approverAccess = [
            SELECT Id
            FROM PermissionSet
            WHERE Name = 'Return_Approver_Access'
            WITH SYSTEM_MODE
            LIMIT 1
        ];

        System.runAs(testUser) {
            insert as system new PermissionSetAssignment(
                AssigneeId = testUser.Id,
                PermissionSetId = approverAccess.Id
            );

            ReturnOrder returnOrder = new ReturnOrder(
                Fee_Exception_Requested__c = true,
                Return_Approver__c = testUser.Id
            );
            insert as system returnOrder;

            insert as system new List<ReturnOrderLineItem>{
                new ReturnOrderLineItem(ReturnOrderId = returnOrder.Id, Type = 'Fee', QuantityReturned = 1),
                new ReturnOrderLineItem(ReturnOrderId = returnOrder.Id, Type = 'Fee', QuantityReturned = 2),
                new ReturnOrderLineItem(ReturnOrderId = returnOrder.Id, Type = 'Order Product', QuantityReturned = 3)
            };
        }
    }

    private static void invokeAsApprover(ReturnApprovalCommitAction.Request request) {
        User approver = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        System.runAs(approver) {
            ReturnApprovalCommitAction.resolveApproval(new List<ReturnApprovalCommitAction.Request>{ request });
        }
    }

    @IsTest
    static void approvalCopiesSharedReasonToEveryLineAtomically() {
        ReturnOrder returnOrder = [
            SELECT Id, Return_Approval_Status__c
            FROM ReturnOrder
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        System.assertEquals('Pending', returnOrder.Return_Approval_Status__c, 'Fee exceptions must enter the approval queue.');

        ReturnApprovalCommitAction.Request request = new ReturnApprovalCommitAction.Request();
        request.returnOrderId = returnOrder.Id;
        request.decision = 'Approved';
        request.decisionReason = 'Approved after policy review';
        request.feeExceptionReason = 'Shared exception accepted';

        Test.startTest();
        invokeAsApprover(request);
        Test.stopTest();

        ReturnOrder savedOrder = [
            SELECT Return_Approval_Status__c, Decision_Reason__c
            FROM ReturnOrder
            WHERE Id = :returnOrder.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Approved', savedOrder.Return_Approval_Status__c);
        System.assertEquals('Approved after policy review', savedOrder.Decision_Reason__c);

        List<ReturnOrderLineItem> savedLines = [
            SELECT Type, Fee_Exception_Reason__c
            FROM ReturnOrderLineItem
            WHERE ReturnOrderId = :returnOrder.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals(3, savedLines.size());
        Integer feeLineCount = 0;
        for (ReturnOrderLineItem lineItem : savedLines) {
            if (lineItem.Type == 'Fee') {
                feeLineCount++;
                System.assertEquals('Shared exception accepted', lineItem.Fee_Exception_Reason__c);
            } else {
                System.assertEquals(null, lineItem.Fee_Exception_Reason__c, 'Product lines must not be marked as fee exceptions.');
            }
        }
        System.assertEquals(2, feeLineCount);
    }

    @IsTest
    static void parentFailureRollsBackFeeLineUpdates() {
        ReturnOrder returnOrder = [
            SELECT Id, Return_Approval_Status__c, Decision_Reason__c
            FROM ReturnOrder
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        ReturnApprovalCommitAction.Request request = new ReturnApprovalCommitAction.Request();
        request.returnOrderId = returnOrder.Id;
        request.decision = 'Approved';
        request.decisionReason = 'Approved after policy review';
        request.feeExceptionReason = 'Shared exception accepted';

        ReturnApprovalCommitAction.forceParentWriteFailureForTest = true;
        Boolean failed = false;
        String failureMessage;
        Test.startTest();
        try {
            invokeAsApprover(request);
        } catch (AuraHandledException caughtError) {
            failed = true;
            failureMessage = caughtError.getMessage();
        } finally {
            ReturnApprovalCommitAction.forceParentWriteFailureForTest = false;
        }
        Test.stopTest();

        System.assert(failed, 'The simulated parent write failure should be surfaced.');
        System.assertEquals('TEST_ONLY_PARENT_WRITE_FAILURE', failureMessage, 'This proves the failure was injected after fee-line DML.');
        ReturnOrder unchangedOrder = [
            SELECT Return_Approval_Status__c, Decision_Reason__c
            FROM ReturnOrder
            WHERE Id = :returnOrder.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Pending', unchangedOrder.Return_Approval_Status__c);
        System.assertEquals(null, unchangedOrder.Decision_Reason__c);
        Integer feeLineCount = 0;
        for (ReturnOrderLineItem lineItem : [
            SELECT Fee_Exception_Reason__c
            FROM ReturnOrderLineItem
            WHERE ReturnOrderId = :returnOrder.Id AND Type = 'Fee'
            WITH SYSTEM_MODE
        ]) {
            feeLineCount++;
            System.assertEquals(null, lineItem.Fee_Exception_Reason__c, 'Fee-line writes must roll back with the parent decision.');
        }
        System.assertEquals(2, feeLineCount, 'The rollback test must verify every fee line.');
    }

    @IsTest
    static void missingSharedFeeReasonLeavesParentAndLinesUnchanged() {
        ReturnOrder returnOrder = [SELECT Id FROM ReturnOrder WITH SYSTEM_MODE LIMIT 1];
        ReturnApprovalCommitAction.Request request = new ReturnApprovalCommitAction.Request();
        request.returnOrderId = returnOrder.Id;
        request.decision = 'Approved';
        request.decisionReason = 'Approved after policy review';
        request.feeExceptionReason = '  ';

        Boolean failed = false;
        Test.startTest();
        try {
            invokeAsApprover(request);
        } catch (AuraHandledException caughtError) {
            failed = true;
        }
        Test.stopTest();

        System.assert(failed, 'Approval of a fee exception must require the shared reason.');
        ReturnOrder unchangedOrder = [
            SELECT Return_Approval_Status__c, Decision_Reason__c
            FROM ReturnOrder
            WHERE Id = :returnOrder.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Pending', unchangedOrder.Return_Approval_Status__c);
        System.assertEquals(null, unchangedOrder.Decision_Reason__c);
        for (ReturnOrderLineItem lineItem : [
            SELECT Fee_Exception_Reason__c
            FROM ReturnOrderLineItem
            WHERE ReturnOrderId = :returnOrder.Id
            WITH SYSTEM_MODE
        ]) {
            System.assertEquals(null, lineItem.Fee_Exception_Reason__c);
        }
    }

    @IsTest
    static void nonAssignedUserCannotResolvePendingReturn() {
        ReturnOrder returnOrder = [SELECT Id, Return_Approval_Status__c FROM ReturnOrder WITH SYSTEM_MODE LIMIT 1];
        returnOrder.Return_Approver__c = null;
        update as system returnOrder;

        ReturnApprovalCommitAction.Request request = new ReturnApprovalCommitAction.Request();
        request.returnOrderId = returnOrder.Id;
        request.decision = 'Rejected';
        request.decisionReason = 'Not eligible';

        Boolean failed = false;
        Test.startTest();
        try {
            invokeAsApprover(request);
        } catch (AuraHandledException caughtError) {
            failed = true;
        }
        Test.stopTest();

        System.assert(failed, 'A return without the current user assigned as approver must not be resolved.');
        ReturnOrder unchangedOrder = [
            SELECT Return_Approval_Status__c, Decision_Reason__c
            FROM ReturnOrder
            WHERE Id = :returnOrder.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Pending', unchangedOrder.Return_Approval_Status__c);
        System.assertEquals(null, unchangedOrder.Decision_Reason__c);
    }

    @IsTest
    static void rejectionRecordsReasonWithoutFeeReason() {
        ReturnOrder returnOrder = [SELECT Id FROM ReturnOrder WITH SYSTEM_MODE LIMIT 1];
        ReturnApprovalCommitAction.Request request = new ReturnApprovalCommitAction.Request();
        request.returnOrderId = returnOrder.Id;
        request.decision = 'Rejected';
        request.decisionReason = 'Return is outside the policy window';

        Test.startTest();
        invokeAsApprover(request);
        Test.stopTest();

        ReturnOrder savedOrder = [
            SELECT Return_Approval_Status__c, Decision_Reason__c
            FROM ReturnOrder
            WHERE Id = :returnOrder.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Rejected', savedOrder.Return_Approval_Status__c);
        System.assertEquals('Return is outside the policy window', savedOrder.Decision_Reason__c);
        for (ReturnOrderLineItem lineItem : [
            SELECT Fee_Exception_Reason__c
            FROM ReturnOrderLineItem
            WHERE ReturnOrderId = :returnOrder.Id AND Type = 'Fee'
            WITH SYSTEM_MODE
        ]) {
            System.assertEquals(null, lineItem.Fee_Exception_Reason__c, 'Rejected fee lines must not be marked as approved.');
        }
    }

    @IsTest
    static void oversizedReasonIsRejectedBeforeAnyWrite() {
        ReturnOrder returnOrder = [SELECT Id FROM ReturnOrder WITH SYSTEM_MODE LIMIT 1];
        ReturnApprovalCommitAction.Request request = new ReturnApprovalCommitAction.Request();
        request.returnOrderId = returnOrder.Id;
        request.decision = 'Approved';
        String longReason = '';
        for (Integer index = 0; index < 256; index++) {
            longReason += 'x';
        }
        request.decisionReason = longReason;
        request.feeExceptionReason = 'Shared exception accepted';

        Boolean failed = false;
        Test.startTest();
        try {
            invokeAsApprover(request);
        } catch (AuraHandledException caughtError) {
            failed = true;
        }
        Test.stopTest();

        System.assert(failed, 'Reasons longer than the Text(255) fields must be rejected.');
        ReturnOrder unchangedOrder = [
            SELECT Return_Approval_Status__c, Decision_Reason__c
            FROM ReturnOrder
            WHERE Id = :returnOrder.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Pending', unchangedOrder.Return_Approval_Status__c);
        System.assertEquals(null, unchangedOrder.Decision_Reason__c);
    }
}
