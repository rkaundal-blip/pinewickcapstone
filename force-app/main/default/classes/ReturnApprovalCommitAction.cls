public with sharing class ReturnApprovalCommitAction {
    /**
     * Commits the approver's decision after locking and rechecking the current ReturnOrder.
     * Read-only approver permissions are intentional: the class verifies the assigned approver
     * and pending state, then performs narrowly scoped system-mode writes within the caller's
     * record-sharing access. A savepoint guarantees the parent decision and line reasons roll back
     * together if either write fails.
     */
    @InvocableMethod(label='Commit Return Approval' description='Rechecks authorization and current status before saving the return approval decision and shared fee exception reason.')
    public static void resolveApproval(List<Request> requests) {
        Savepoint savepoint = Database.setSavepoint();
        try {
            if (requests == null || requests.isEmpty()) {
                throw new ApprovalCommitException(Label.ReturnApprovalInvalidRequest);
            }

            Set<Id> returnOrderIds = new Set<Id>();
            Map<Id, Request> requestByReturnOrderId = new Map<Id, Request>();
            for (Request request : requests) {
                if (request == null || request.returnOrderId == null) {
                    throw new ApprovalCommitException(Label.ReturnApprovalInvalidRequest);
                }
                if (requestByReturnOrderId.containsKey(request.returnOrderId)) {
                    throw new ApprovalCommitException(Label.ReturnApprovalInvalidRequest);
                }
                returnOrderIds.add(request.returnOrderId);
                requestByReturnOrderId.put(request.returnOrderId, request);
                validateRequest(request);
            }

            Map<Id, ReturnOrder> currentById = new Map<Id, ReturnOrder>([
                SELECT Id, Return_Approver__c, Return_Approval_Status__c, Fee_Exception_Requested__c
                FROM ReturnOrder
                WHERE Id IN :returnOrderIds
                WITH USER_MODE
                FOR UPDATE
            ]);

            List<ReturnOrder> parentUpdates = new List<ReturnOrder>();
            Set<Id> approvedFeeExceptionIds = new Set<Id>();
            Map<Id, String> feeReasonByReturnOrderId = new Map<Id, String>();
            for (Id returnOrderId : returnOrderIds) {
                ReturnOrder current = currentById.get(returnOrderId);
                Request request = requestByReturnOrderId.get(returnOrderId);
                if (current == null) {
                    throw new ApprovalCommitException(Label.ReturnApprovalNoLongerPending);
                }
                if (current.Return_Approver__c != UserInfo.getUserId()) {
                    throw new ApprovalCommitException(Label.ReturnApprovalUnauthorized);
                }
                if (current.Return_Approval_Status__c != 'Pending') {
                    throw new ApprovalCommitException(Label.ReturnApprovalNoLongerPending);
                }
                if (request.decision == 'Approved' && current.Fee_Exception_Requested__c == true && String.isBlank(request.feeExceptionReason)) {
                    throw new ApprovalCommitException(Label.ReturnApprovalFeeReasonRequired);
                }

                parentUpdates.add(new ReturnOrder(
                    Id = returnOrderId,
                    Return_Approval_Status__c = request.decision,
                    Decision_Reason__c = request.decisionReason.trim()
                ));

                if (request.decision == 'Approved' && current.Fee_Exception_Requested__c == true) {
                    approvedFeeExceptionIds.add(returnOrderId);
                    feeReasonByReturnOrderId.put(returnOrderId, request.feeExceptionReason.trim());
                }
            }

            List<ReturnOrderLineItem> lineUpdates = new List<ReturnOrderLineItem>();
            Set<Id> feeLineParentIds = new Set<Id>();
            if (!approvedFeeExceptionIds.isEmpty()) {
                for (ReturnOrderLineItem lineItem : [
                    SELECT Id, ReturnOrderId
                    FROM ReturnOrderLineItem
                    WHERE ReturnOrderId IN :approvedFeeExceptionIds
                    AND Type = 'Fee'
                    WITH USER_MODE
                    FOR UPDATE
                ]) {
                    lineItem.Fee_Exception_Reason__c = feeReasonByReturnOrderId.get(lineItem.ReturnOrderId);
                    lineUpdates.add(lineItem);
                    feeLineParentIds.add(lineItem.ReturnOrderId);
                }
                if (feeLineParentIds.size() != approvedFeeExceptionIds.size()) {
                    throw new ApprovalCommitException(Label.ReturnApprovalFeeLineMissing);
                }
            }

            // Save fee-line reasons first; the parent status update runs notifications last.
            // Explicit system-mode writes are limited to the line-reason field and the two
            // approval fields; this class still enforces record sharing and rechecks the approver.
            if (!lineUpdates.isEmpty()) {
                update as system lineUpdates;
            }
            if (forceParentWriteFailureForTest) {
                throw new ApprovalCommitException('TEST_ONLY_PARENT_WRITE_FAILURE');
            }
            update as system parentUpdates;
        } catch (ApprovalCommitException approvalError) {
            Database.rollback(savepoint);
            AuraHandledException handledException = new AuraHandledException(approvalError.getMessage());
            handledException.setMessage(approvalError.getMessage());
            throw handledException;
        } catch (Exception saveError) {
            Database.rollback(savepoint);
            AuraHandledException handledException = new AuraHandledException(Label.ReturnApprovalSaveError);
            handledException.setMessage(Label.ReturnApprovalSaveError);
            throw handledException;
        }
    }

    private static void validateRequest(Request request) {
        if (request.decision != 'Approved' && request.decision != 'Rejected') {
            throw new ApprovalCommitException(Label.ReturnApprovalInvalidRequest);
        }
        if (String.isBlank(request.decisionReason)) {
            throw new ApprovalCommitException(Label.ReturnApprovalDecisionReasonRequired);
        }
        if (request.decisionReason.trim().length() > 255) {
            throw new ApprovalCommitException(Label.ReturnApprovalDecisionReasonTooLong);
        }
        if (String.isNotBlank(request.feeExceptionReason) && request.feeExceptionReason.trim().length() > 255) {
            throw new ApprovalCommitException(Label.ReturnApprovalFeeReasonTooLong);
        }
    }

    @TestVisible
    private static Boolean forceParentWriteFailureForTest = false;

    public class Request {
        @InvocableVariable(label='Return Order Id' required=true)
        public Id returnOrderId;

        @InvocableVariable(label='Approval Decision' required=true)
        public String decision;

        @InvocableVariable(label='Decision Reason' required=true)
        public String decisionReason;

        @InvocableVariable(label='Shared Fee Exception Reason')
        public String feeExceptionReason;
    }

    private class ApprovalCommitException extends Exception {}
}
