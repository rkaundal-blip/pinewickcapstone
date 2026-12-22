import { LightningElement, api, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import getReturnableLines from '@salesforce/apex/ReturnEligibilityController.getReturnableLines';
import validateSelections from '@salesforce/apex/ReturnEligibilityController.validateSelections';
import TITLE from '@salesforce/label/c.SR12_Title';
import INTRO from '@salesforce/label/c.SR12_Intro';
import NO_ORDER from '@salesforce/label/c.SR12_NoOrder';
import LOADING from '@salesforce/label/c.SR12_Loading';
import LOAD_ERROR from '@salesforce/label/c.SR12_LoadError';
import REFRESH from '@salesforce/label/c.SR12_Refresh';
import ORDER_LINES from '@salesforce/label/c.SR12_OrderLines';
import NO_LINES from '@salesforce/label/c.SR12_NoLines';
import LINE from '@salesforce/label/c.SR12_Line';
import SHIP_DATE from '@salesforce/label/c.SR12_ShipDate';
import AVAILABLE from '@salesforce/label/c.SR12_Available';
import QUANTITY from '@salesforce/label/c.SR12_Quantity';
import CONDITION from '@salesforce/label/c.SR12_Condition';
import NEW_CONDITION from '@salesforce/label/c.SR12_New';
import OPENED_CONDITION from '@salesforce/label/c.SR12_Opened';
import USED_CONDITION from '@salesforce/label/c.SR12_Used';
import ELIGIBLE from '@salesforce/label/c.SR12_Eligible';
import NOT_ELIGIBLE from '@salesforce/label/c.SR12_NotEligible';
import WARRANTY_STATUS from '@salesforce/label/c.SR12_WarrantyStatus';
import SELECT_LINE from '@salesforce/label/c.SR12_SelectLine';
import REVIEW_BUTTON from '@salesforce/label/c.SR12_ReviewButton';
import SELECT_ELIGIBLE from '@salesforce/label/c.SR12_SelectEligible';
import SELECTED_LINES from '@salesforce/label/c.SR12_SelectedLines';

const CONDITION_OPTIONS = [
    { label: NEW_CONDITION, value: 'New' },
    { label: OPENED_CONDITION, value: 'Opened' },
    { label: USED_CONDITION, value: 'Used' }
];

const labels = {
    title: TITLE,
    intro: INTRO,
    noOrder: NO_ORDER,
    loading: LOADING,
    loadError: LOAD_ERROR,
    refresh: REFRESH,
    orderLines: ORDER_LINES,
    noLines: NO_LINES,
    line: LINE,
    shipDate: SHIP_DATE,
    available: AVAILABLE,
    quantity: QUANTITY,
    condition: CONDITION,
    selectLine: SELECT_LINE,
    reviewButton: REVIEW_BUTTON
};

export default class ReturnEligibility extends LightningElement {
    _orderSummaryId;
    _lines = [];
    _loading = false;
    _loadError = false;
    _reviewing = false;
    _wiredLines;
    _selectionRevision = 0;
    _validationSequence = 0;
    _lineValidationTokens = new Map();
    actionMessage = '';
    actionError = false;

    labels = labels;
    conditionOptions = CONDITION_OPTIONS;

    @api
    get orderSummaryId() {
        return this._orderSummaryId;
    }

    set orderSummaryId(value) {
        if (value === this._orderSummaryId) {
            return;
        }
        this._orderSummaryId = value;
        this.invalidatePendingValidations();
        this._lines = [];
        this.dispatchSelectionChange();
    }

    @wire(getReturnableLines, { orderSummaryId: '$orderSummaryId' })
    wiredReturnableLines(value) {
        this._wiredLines = value;
        const { data, error } = value;
        if (data) {
            this.isLoading = false;
            this.loadError = false;
            this.lines = data;
            this.actionMessage = '';
        } else if (error) {
            this.isLoading = false;
            this.loadError = true;
            this.lines = [];
        } else {
            this.isLoading = Boolean(this.orderSummaryId);
        }
    }

    @api
    get lines() {
        return this._lines;
    }

    set lines(value) {
        this.invalidatePendingValidations();
        this._lines = (value || []).map((item) => this.decorateLine(item));
        this.dispatchSelectionChange();
    }

    @api
    get isLoading() {
        return this._loading;
    }

    set isLoading(value) {
        this._loading = Boolean(value);
    }

    @api
    get loadError() {
        return this._loadError;
    }

    set loadError(value) {
        this._loadError = Boolean(value);
    }

    get hasLines() {
        return this._lines.length > 0;
    }

    get missingOrderId() {
        return !this.orderSummaryId && !this._loading && !this._loadError;
    }

    get selectedCount() {
        return this._lines.filter((item) => item.selected && item.eligible).length;
    }

    get selectedCountLabel() {
        return SELECTED_LINES.replace('{0}', String(this.selectedCount));
    }

    get isReviewDisabled() {
        return this.selectedCount === 0 || this._loading || this._reviewing;
    }

    get actionMessageClass() {
        return this.actionError ? 'action-message error' : 'action-message';
    }

    decorateLine(item) {
        const eligible = Boolean(item.eligible);
        const selected = Boolean(item.selected) && eligible;
        return {
            ...item,
            selected,
            returnCondition: item.returnCondition || 'New',
            requestedQuantity: item.requestedQuantity === undefined ? 1 : item.requestedQuantity,
            selectionDisabled: !eligible || Number(item.availableQuantity) <= 0,
            conditionDisabled: !eligible && !item.warrantyRoute,
            showControls: (eligible || item.warrantyRoute) && Number(item.availableQuantity) > 0,
            statusLabel: item.warrantyRoute ? WARRANTY_STATUS : (eligible ? ELIGIBLE : NOT_ELIGIBLE),
            statusClass: eligible ? 'status eligible' : 'status blocked',
            cardClass: selected ? 'line-card selected' : 'line-card',
            descriptionId: `line-description-${item.orderItemSummaryId}`
        };
    }

    async handleSelectionChange(event) {
        const lineId = event.target.dataset.lineId;
        const selected = event.target.checked;
        this._selectionRevision += 1;
        this._lines = this._lines.map((line) => line.orderItemSummaryId === lineId
            ? this.decorateLine({ ...line, selected, selectionValid: false })
            : line);
        this.actionMessage = '';
        this.actionError = false;
        if (selected) {
            this.dispatchSelectionChange();
            await this.revalidateLine(lineId);
        } else {
            this.invalidateLineValidation(lineId);
            this.dispatchSelectionChange();
        }
    }

    async handleQuantityChange(event) {
        const lineId = event.target.dataset.lineId;
        this._selectionRevision += 1;
        this._lines = this._lines.map((line) => line.orderItemSummaryId === lineId
            ? this.decorateLine({ ...line, requestedQuantity: event.target.value, selectionValid: false })
            : line);
        this.actionMessage = '';
        this.actionError = false;
        this.dispatchSelectionChange();
        await this.revalidateLine(lineId);
    }

    async handleConditionChange(event) {
        const lineId = event.target.dataset.lineId;
        this._selectionRevision += 1;
        this._lines = this._lines.map((line) => line.orderItemSummaryId === lineId
            ? this.decorateLine({ ...line, returnCondition: event.detail.value, selectionValid: false })
            : line);
        this.actionMessage = '';
        this.actionError = false;
        this.dispatchSelectionChange();
        await this.revalidateLine(lineId);
    }

    invalidateLineValidation(lineId) {
        this._validationSequence += 1;
        this._lineValidationTokens.set(lineId, this._validationSequence);
    }

    invalidatePendingValidations() {
        this._selectionRevision += 1;
        this._validationSequence += 1;
        this._lineValidationTokens.clear();
    }

    async revalidateLine(lineId) {
        const line = this._lines.find((item) => item.orderItemSummaryId === lineId);
        const requestOrderSummaryId = this.orderSummaryId;
        if (!line || !requestOrderSummaryId) {
            return false;
        }
        this._validationSequence += 1;
        const requestToken = this._validationSequence;
        this._lineValidationTokens.set(lineId, requestToken);
        try {
            const results = await validateSelections({
                orderSummaryId: requestOrderSummaryId,
                selections: [{
                    orderItemSummaryId: line.orderItemSummaryId,
                    requestedQuantity: line.requestedQuantity,
                    returnCondition: line.returnCondition
                }]
            });
            if (this.orderSummaryId !== requestOrderSummaryId
                || this._lineValidationTokens.get(lineId) !== requestToken) {
                return false;
            }
            this.applyValidationResults(results);
            this.dispatchSelectionChange();
            return Boolean(results?.length && results[0].eligible && results[0].selectionValid);
        } catch (error) {
            if (this.orderSummaryId === requestOrderSummaryId
                && this._lineValidationTokens.get(lineId) === requestToken) {
                this._lines = this._lines.map((current) => current.orderItemSummaryId === lineId
                    ? this.decorateLine({ ...current, selected: false, selectionValid: false })
                    : current);
                this.actionMessage = LOAD_ERROR;
                this.actionError = true;
                this.dispatchSelectionChange();
            }
            return false;
        }
    }

    applyValidationResults(results) {
        const resultsById = new Map((results || []).map((result) => [result.orderItemSummaryId, result]));
        this._lines = this._lines.map((line) => {
            const result = resultsById.get(line.orderItemSummaryId);
            return result ? this.decorateLine({ ...line, ...result, selected: line.selected }) : line;
        });
    }

    dispatchSelectionChange() {
        const selectedLines = this._lines.filter((line) =>
            line.selected && line.eligible && line.selectionValid !== false
        ).map((line) => ({
            orderItemSummaryId: line.orderItemSummaryId,
            requestedQuantity: line.requestedQuantity,
            returnCondition: line.returnCondition
        }));
        this.dispatchEvent(new CustomEvent('returnselectionchange', {
            detail: { orderSummaryId: this.orderSummaryId, lines: selectedLines },
            bubbles: true,
            composed: true
        }));
    }

    invalidateSelectedLines() {
        this._lines = this._lines.map((line) => line.selected
            ? this.decorateLine({ ...line, selectionValid: false })
            : line);
        this.dispatchSelectionChange();
    }

    async handleReview() {
        const selectedLines = this._lines.filter((line) => line.selected && line.eligible);
        if (selectedLines.length === 0) {
            this.actionMessage = SELECT_ELIGIBLE;
            this.actionError = true;
            return;
        }
        this._reviewing = true;
        this.actionMessage = '';
        this.actionError = false;
        this.invalidatePendingValidations();
        const requestOrderSummaryId = this.orderSummaryId;
        const requestRevision = this._selectionRevision;
        try {
            const results = await validateSelections({
                orderSummaryId: requestOrderSummaryId,
                selections: selectedLines.map((line) => ({
                    orderItemSummaryId: line.orderItemSummaryId,
                    requestedQuantity: line.requestedQuantity,
                    returnCondition: line.returnCondition
                }))
            });
            if (this.orderSummaryId !== requestOrderSummaryId
                || this._selectionRevision !== requestRevision) {
                return;
            }
            this.applyValidationResults(results);
            const rejected = results.find((result) => !result.eligible || !result.selectionValid);
            if (rejected || results.length !== selectedLines.length) {
                this.invalidateSelectedLines();
                this.actionMessage = rejected?.message || LOAD_ERROR;
                this.actionError = true;
                return;
            }
            this.dispatchSelectionChange();
            this.dispatchEvent(new CustomEvent('returnreviewrequest', {
                detail: {
                    orderSummaryId: requestOrderSummaryId,
                    lines: results.map((line) => ({
                        orderItemSummaryId: line.orderItemSummaryId,
                        requestedQuantity: line.requestedQuantity,
                        returnCondition: line.returnCondition,
                        availableQuantity: line.availableQuantity,
                        eligibilityCategory: line.eligibilityCategory
                    }))
                },
                bubbles: true,
                composed: true
            }));
        } catch (error) {
            if (this.orderSummaryId === requestOrderSummaryId
                && this._selectionRevision === requestRevision) {
                this.invalidateSelectedLines();
                this.actionMessage = LOAD_ERROR;
                this.actionError = true;
            }
        } finally {
            this._reviewing = false;
        }
    }

    async handleRefresh() {
        this.invalidatePendingValidations();
        this.invalidateSelectedLines();
        this.actionMessage = '';
        this.actionError = false;
        this.isLoading = true;
        try {
            await refreshApex(this._wiredLines);
        } catch (error) {
            this.invalidateSelectedLines();
            this.loadError = true;
            this.isLoading = false;
        }
    }
}
