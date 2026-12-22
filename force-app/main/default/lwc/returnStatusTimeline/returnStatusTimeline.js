import { LightningElement, api, wire } from 'lwc';
import { CurrentPageReference } from 'lightning/navigation';
import getReturnStatuses from '@salesforce/apex/ReturnStatusController.getReturnStatuses';
import title from '@salesforce/label/c.ReturnStatusTitle';
import intro from '@salesforce/label/c.ReturnStatusIntro';
import loading from '@salesforce/label/c.ReturnStatusLoading';
import loadError from '@salesforce/label/c.ReturnStatusLoadError';
import noContext from '@salesforce/label/c.ReturnStatusNoContext';
import noReturns from '@salesforce/label/c.ReturnStatusNoReturns';
import reference from '@salesforce/label/c.ReturnStatusReference';
import rmaNumber from '@salesforce/label/c.ReturnStatusRmaNumber';
import submitted from '@salesforce/label/c.ReturnStatusSubmitted';
import timelineHeading from '@salesforce/label/c.ReturnStatusTimelineHeading';
import requestedStage from '@salesforce/label/c.ReturnStatusRequestedStage';
import requestedHelp from '@salesforce/label/c.ReturnStatusRequestedHelp';
import rmaStage from '@salesforce/label/c.ReturnStatusRmaStage';
import rmaHelp from '@salesforce/label/c.ReturnStatusRmaHelp';
import transitStage from '@salesforce/label/c.ReturnStatusTransitStage';
import transitHelp from '@salesforce/label/c.ReturnStatusTransitHelp';
import receivedStage from '@salesforce/label/c.ReturnStatusReceivedStage';
import receivedHelp from '@salesforce/label/c.ReturnStatusReceivedHelp';
import creditedStage from '@salesforce/label/c.ReturnStatusCreditedStage';
import creditedHelp from '@salesforce/label/c.ReturnStatusCreditedHelp';
import linesHeading from '@salesforce/label/c.ReturnStatusLinesHeading';
import lineLabel from '@salesforce/label/c.ReturnStatusLineLabel';
import quantityReceived from '@salesforce/label/c.ReturnStatusQuantityReceived';
import receiptPending from '@salesforce/label/c.ReturnStatusReceiptPending';
import creditHeading from '@salesforce/label/c.ReturnStatusCreditHeading';
import creditMemoNumber from '@salesforce/label/c.ReturnStatusCreditMemoNumber';
import creditAmount from '@salesforce/label/c.ReturnStatusCreditAmount';
import creditPending from '@salesforce/label/c.ReturnStatusCreditPending';
import lastUpdated from '@salesforce/label/c.ReturnStatusLastUpdated';
import exceptionTitle from '@salesforce/label/c.ReturnStatusExceptionTitle';
import exceptionMessage from '@salesforce/label/c.ReturnStatusExceptionMessage';

const STAGE_DEFINITIONS = [
    { key: 'requested', value: 'Requested', title: requestedStage, description: requestedHelp },
    { key: 'rma', value: 'RMA_Issued', title: rmaStage, description: rmaHelp },
    { key: 'transit', value: 'In_Transit', title: transitStage, description: transitHelp },
    { key: 'received', value: 'Received', title: receivedStage, description: receivedHelp },
    { key: 'credited', value: 'Credited', title: creditedStage, description: creditedHelp }
];

const LABEL_BY_STATUS = {
    Requested: requestedStage,
    RMA_Issued: rmaStage,
    In_Transit: transitStage,
    Received: receivedStage,
    Credited: creditedStage,
    Exception: exceptionTitle
};

export default class ReturnStatusTimeline extends LightningElement {
    @api
    get recordId() {
        return this._recordId;
    }
    set recordId(value) {
        this._recordId = value;
        this.loadStatuses();
    }

    @api
    get orderSummaryId() {
        return this._orderSummaryId;
    }
    set orderSummaryId(value) {
        this._orderSummaryId = value;
        this.loadStatuses();
    }

    labels = {
        title,
        intro,
        loading,
        loadError,
        noContext,
        noReturns,
        reference,
        rmaNumber,
        submitted,
        timelineHeading,
        linesHeading,
        lineLabel,
        quantityReceived,
        receiptPending,
        creditHeading,
        creditMemoNumber,
        creditAmount,
        creditPending,
        lastUpdated,
        exceptionTitle,
        exceptionMessage
    };

    _recordId;
    _orderSummaryId;
    _pageReference;
    _lastRequestedId;
    _requestSequence = 0;
    returnStatuses = [];
    isLoading = false;
    hasError = false;

    @wire(CurrentPageReference)
    wiredPageReference(pageReference) {
        this._pageReference = pageReference;
        this.loadStatuses();
    }

    get resolvedOrderSummaryId() {
        return this._orderSummaryId ||
            this._recordId ||
            this._pageReference?.attributes?.recordId ||
            this._pageReference?.state?.recordId ||
            null;
    }

    get hasOrderContext() {
        return Boolean(this.resolvedOrderSummaryId);
    }

    get hasReturns() {
        return this.returnStatuses.length > 0;
    }

    get showNoReturns() {
        return !this.isLoading && !this.hasError && this.hasOrderContext && !this.hasReturns;
    }

    get showNoContext() {
        return !this.isLoading && !this.hasError && !this.hasOrderContext;
    }

    get returns() {
        return this.returnStatuses.map((item) => this.decorateReturn(item));
    }

    async loadStatuses() {
        const orderSummaryId = this.resolvedOrderSummaryId;
        if (!orderSummaryId) {
            this._requestSequence += 1;
            this._lastRequestedId = null;
            this.returnStatuses = [];
            this.isLoading = false;
            this.hasError = false;
            return;
        }
        if (orderSummaryId === this._lastRequestedId) {
            return;
        }

        this._lastRequestedId = orderSummaryId;
        this.returnStatuses = [];
        const requestSequence = ++this._requestSequence;
        this.isLoading = true;
        this.hasError = false;
        try {
            const result = await getReturnStatuses({ orderSummaryId });
            if (requestSequence === this._requestSequence) {
                this.returnStatuses = Array.isArray(result) ? result : [];
            }
        } catch (error) {
            if (requestSequence === this._requestSequence) {
                this.returnStatuses = [];
                this.hasError = true;
            }
        } finally {
            if (requestSequence === this._requestSequence) {
                this.isLoading = false;
            }
        }
    }

    decorateReturn(item) {
        const creditConfirmed = item.erpStatus === 'Credited' &&
            Boolean(item.creditMemoNumber && item.creditMemoNumber.trim()) &&
            item.creditMemoAmount !== null && item.creditMemoAmount !== undefined;
        const requestNeedsHelp = item.requestStatus === 'Action_Required' || item.erpStatus === 'Exception';
        const statusForTimeline = creditConfirmed
            ? 'Credited'
            : item.erpStatus === 'Credited'
                ? 'Received'
                : item.erpStatus || (item.requestStatus === 'RMA_Issued' ? 'RMA_Issued' : 'Requested');
        const currentIndex = this.getCurrentStageIndex(statusForTimeline);
        const submittedAt = item.submittedAt || null;
        const steps = STAGE_DEFINITIONS.map((stage, index) => {
            const done = index < currentIndex || (index === 0 && Boolean(submittedAt));
            const current = index === currentIndex && !done;
            return {
                ...stage,
                done,
                current,
                className: `step${done ? ' done' : ''}${current ? ' current' : ''}`,
                marker: done ? '✓' : String(index + 1)
            };
        });
        const lines = (item.lines || []).map((line, index) => ({
            ...line,
            displayLineNumber: line.lineNumber || String(index + 1),
            hasReceiptQuantity: line.quantityReceived !== null && line.quantityReceived !== undefined
        }));
        return {
            ...item,
            submittedAt,
            creditConfirmed,
            requestNeedsHelp,
            currentStatusLabel: requestNeedsHelp ? exceptionTitle : (LABEL_BY_STATUS[statusForTimeline] || requestedStage),
            showRmaNumber: Boolean(item.rmaNumber),
            showLastUpdated: Boolean(item.statusSyncedAt),
            hasLines: lines.length > 0,
            steps,
            lines
        };
    }

    getCurrentStageIndex(status) {
        const index = STAGE_DEFINITIONS.findIndex((stage) => stage.value === status);
        return index < 0 ? 0 : index;
    }
}
