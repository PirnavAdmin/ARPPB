using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;

namespace AgriPurchaseBilling.Application.Services
{
    public class CustomerOrderService : ICustomerOrderService
    {
        private const int MaxPageSize = 100;

        private static readonly HashSet<string> AllowedSortOrders = new(StringComparer.OrdinalIgnoreCase)
        {
            "asc",
            "desc"
        };

        private static readonly Dictionary<string, string> SortByAllowlist = new(StringComparer.OrdinalIgnoreCase)
        {
            ["orderdate"] = "orderdate",
            ["order_date"] = "orderdate",
            ["date"] = "orderdate",
            ["ordercode"] = "ordercode",
            ["order_code"] = "ordercode",
            ["orderid"] = "ordercode",
            ["id"] = "ordercode",
            ["totalamount"] = "totalamount",
            ["total_amount"] = "totalamount",
            ["amount"] = "totalamount",
            ["orderstatus"] = "orderstatus",
            ["order_status"] = "orderstatus",
            ["status"] = "orderstatus"
        };

        private static readonly Dictionary<string, string> StatusNormalizationMap = new(StringComparer.OrdinalIgnoreCase)
        {
            ["all"] = "all",
            ["all orders"] = "all",
            ["new"] = "new",
            ["confirmed"] = "confirmed",
            ["processing"] = "processing",
            ["packed"] = "packed",
            ["shipped"] = "shipped",
            ["dispatched"] = "shipped",
            ["in transit"] = "shipped",
            ["in_transit"] = "shipped",
            ["out for delivery"] = "shipped",
            ["out_for_delivery"] = "shipped",
            ["delivered"] = "delivered",
            ["completed"] = "completed",
            ["cancelled"] = "cancelled",
            ["canceled"] = "cancelled"
        };

        private static readonly Dictionary<string, string> DatePresetNormalizationMap = new(StringComparer.OrdinalIgnoreCase)
        {
            ["all"] = "all_time",
            ["all_time"] = "all_time",
            ["today"] = "today",
            ["last7"] = "last_7_days",
            ["last_7_days"] = "last_7_days",
            ["last30"] = "last_30_days",
            ["last_30_days"] = "last_30_days",
            ["thismonth"] = "this_month",
            ["this_month"] = "this_month",
            ["lastmonth"] = "last_month",
            ["last_month"] = "last_month",
            ["custom"] = "custom"
        };

        private readonly ICustomerOrderRepository _orderRepository;

        public CustomerOrderService(ICustomerOrderRepository orderRepository)
        {
            _orderRepository = orderRepository;
        }

        public async Task<ApiResponse<CustomerOrderPagedDto>> GetOrdersAsync(
            long customerUserId,
            CustomerOrderQueryDto query,
            CancellationToken cancellationToken = default)
        {
            if (customerUserId <= 0)
            {
                return ApiResponse<CustomerOrderPagedDto>.Fail("Invalid authenticated customer identity.");
            }

            query ??= new CustomerOrderQueryDto();

            if (query.Page < 1)
            {
                return ApiResponse<CustomerOrderPagedDto>.Fail("Page must be greater than or equal to 1.");
            }

            if (query.PageSize < 1 || query.PageSize > MaxPageSize)
            {
                return ApiResponse<CustomerOrderPagedDto>.Fail($"PageSize must be between 1 and {MaxPageSize}.");
            }

            string? normalizedStatus = null;
            if (!string.IsNullOrWhiteSpace(query.Status))
            {
                string rawStatus = query.Status.Trim();
                if (!StatusNormalizationMap.TryGetValue(rawStatus, out string? mappedStatus))
                {
                    return ApiResponse<CustomerOrderPagedDto>.Fail(
                        "Invalid status value. Supported values are: all, new, confirmed, processing, packed, shipped, delivered, completed, cancelled.");
                }

                normalizedStatus = mappedStatus == "all" ? null : mappedStatus;
            }

            string? normalizedCategory = null;
            if (!string.IsNullOrWhiteSpace(query.Category) &&
                !string.Equals(query.Category.Trim(), "all", StringComparison.OrdinalIgnoreCase))
            {
                normalizedCategory = query.Category.Trim().ToLowerInvariant();
            }

            string normalizedDatePreset = "all_time";
            if (!string.IsNullOrWhiteSpace(query.DatePreset))
            {
                string rawPreset = query.DatePreset.Trim();
                if (!DatePresetNormalizationMap.TryGetValue(rawPreset, out string? mappedPreset))
                {
                    return ApiResponse<CustomerOrderPagedDto>.Fail(
                        "Invalid datePreset value. Supported values are: all, today, last_7_days, last_30_days, this_month, last_month, custom.");
                }

                normalizedDatePreset = mappedPreset;
            }

            if (query.FromDate.HasValue && query.ToDate.HasValue && query.FromDate.Value.Date > query.ToDate.Value.Date)
            {
                return ApiResponse<CustomerOrderPagedDto>.Fail("fromDate cannot be greater than toDate.");
            }

            if (normalizedDatePreset == "custom" && !query.FromDate.HasValue && !query.ToDate.HasValue)
            {
                return ApiResponse<CustomerOrderPagedDto>.Fail(
                    "At least one of fromDate or toDate is required when datePreset is custom.");
            }

            string rawSortBy = string.IsNullOrWhiteSpace(query.SortBy) ? "orderDate" : query.SortBy.Trim();
            if (!SortByAllowlist.TryGetValue(rawSortBy, out string? normalizedSortBy))
            {
                return ApiResponse<CustomerOrderPagedDto>.Fail(
                    "Invalid sortBy value. Supported values are: orderDate, orderCode, totalAmount, orderStatus.");
            }

            string rawSortOrder = string.IsNullOrWhiteSpace(query.SortOrder) ? "desc" : query.SortOrder.Trim();
            if (!AllowedSortOrders.Contains(rawSortOrder))
            {
                return ApiResponse<CustomerOrderPagedDto>.Fail(
                    "Invalid sortOrder value. Supported values are: asc, desc.");
            }

            bool isAsc = string.Equals(rawSortOrder, "asc", StringComparison.OrdinalIgnoreCase);

            DateTime today = GetBusinessTodayDate(DateTime.UtcNow);
            var (effectiveFromDate, effectiveToDate) = ResolveDateRange(normalizedDatePreset, query.FromDate, query.ToDate, today);

            var pagedResult = await _orderRepository.GetOrdersAsync(
                customerUserId,
                query,
                effectiveFromDate,
                effectiveToDate,
                normalizedStatus,
                normalizedCategory,
                normalizedSortBy,
                isAsc,
                cancellationToken);

            return ApiResponse<CustomerOrderPagedDto>.Ok(
                pagedResult,
                "Customer orders retrieved successfully.");
        }

        public async Task<ApiResponse<CustomerOrderDetailDto>> GetOrderByIdAsync(
            long customerUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default)
        {
            if (customerUserId <= 0)
            {
                return ApiResponse<CustomerOrderDetailDto>.Fail("Invalid authenticated customer identity.");
            }

            if (string.IsNullOrWhiteSpace(orderIdentifier))
            {
                return ApiResponse<CustomerOrderDetailDto>.Fail("Order identifier is required.");
            }

            var detail = await _orderRepository.GetOrderByIdAsync(customerUserId, orderIdentifier.Trim(), cancellationToken);
            if (detail == null)
            {
                return ApiResponse<CustomerOrderDetailDto>.Fail("Order not found.");
            }

            return ApiResponse<CustomerOrderDetailDto>.Ok(
                detail,
                "Customer order details retrieved successfully.");
        }

        public static (DateTime? FromDate, DateTime? ToDate) ResolveDateRange(
            string normalizedPreset,
            DateTime? fromDate,
            DateTime? toDate,
            DateTime todayBusinessDate)
        {
            DateTime today = todayBusinessDate.Date;

            return normalizedPreset switch
            {
                "today" => (today, today),
                "last_7_days" => (today.AddDays(-6), today),
                "last_30_days" => (today.AddDays(-29), today),
                "this_month" => (new DateTime(today.Year, today.Month, 1), today),
                "last_month" => (
                    new DateTime(today.Year, today.Month, 1).AddMonths(-1),
                    new DateTime(today.Year, today.Month, 1).AddDays(-1)),
                "custom" => (fromDate?.Date, toDate?.Date),
                _ => (fromDate?.Date, toDate?.Date)
            };
        }

        public static DateTime GetBusinessTodayDate(DateTime utcNow)
        {
            DateTime normalizedUtc = utcNow.Kind == DateTimeKind.Utc
                ? utcNow
                : DateTime.SpecifyKind(utcNow, DateTimeKind.Utc);

            try
            {
                var istZone = TimeZoneInfo.FindSystemTimeZoneById("India Standard Time");
                return TimeZoneInfo.ConvertTimeFromUtc(normalizedUtc, istZone).Date;
            }
            catch (TimeZoneNotFoundException)
            {
                return normalizedUtc.AddHours(5).AddMinutes(30).Date;
            }
        }

        public async Task<(int StatusCode, ApiResponse<CustomerOrderPaymentDetailsDto> Response)> GetOrderPaymentDetailsAsync(
            long customerUserId,
            string orderIdentifier,
            decimal? requestedAmount = null,
            CancellationToken cancellationToken = default)
        {
            if (customerUserId <= 0)
            {
                return (401, ApiResponse<CustomerOrderPaymentDetailsDto>.Fail("Invalid authenticated customer identity."));
            }

            if (string.IsNullOrWhiteSpace(orderIdentifier))
            {
                return (400, ApiResponse<CustomerOrderPaymentDetailsDto>.Fail("Order identifier is required."));
            }

            if (requestedAmount.HasValue)
            {
                if (requestedAmount.Value <= 0m)
                {
                    return (400, ApiResponse<CustomerOrderPaymentDetailsDto>.Fail("Requested payment amount must be greater than zero."));
                }

                if (decimal.Round(requestedAmount.Value, 2, MidpointRounding.AwayFromZero) != requestedAmount.Value)
                {
                    return (400, ApiResponse<CustomerOrderPaymentDetailsDto>.Fail("Requested payment amount may have at most 2 decimal places."));
                }
            }

            var (statusCode, errorMessage, details) = await _orderRepository.GetOrderPaymentDetailsAsync(
                customerUserId,
                orderIdentifier.Trim(),
                requestedAmount,
                cancellationToken);

            if (statusCode != 200 || details == null)
            {
                return (statusCode == 200 ? 404 : statusCode,
                    ApiResponse<CustomerOrderPaymentDetailsDto>.Fail(errorMessage ?? "Order not found."));
            }

            return (200, ApiResponse<CustomerOrderPaymentDetailsDto>.Ok(
                details,
                "Order payment details retrieved successfully."));
        }

        public async Task<(int StatusCode, ApiResponse<CustomerOrderPaymentsSummaryDto> Response)> GetOrderPaymentsAsync(
            long customerUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default)
        {
            if (customerUserId <= 0)
            {
                return (401, ApiResponse<CustomerOrderPaymentsSummaryDto>.Fail("Invalid authenticated customer identity."));
            }

            if (string.IsNullOrWhiteSpace(orderIdentifier))
            {
                return (400, ApiResponse<CustomerOrderPaymentsSummaryDto>.Fail("Order identifier is required."));
            }

            var (statusCode, errorMessage, summary) = await _orderRepository.GetOrderPaymentsAsync(
                customerUserId,
                orderIdentifier.Trim(),
                cancellationToken);

            if (statusCode != 200 || summary == null)
            {
                return (statusCode == 200 ? 404 : statusCode,
                    ApiResponse<CustomerOrderPaymentsSummaryDto>.Fail(errorMessage ?? "Order not found."));
            }

            return (200, ApiResponse<CustomerOrderPaymentsSummaryDto>.Ok(
                summary,
                "Order payment summary and history retrieved successfully."));
        }

        public Task<List<CustomerOrderPaymentBatchSummaryDto>> GetPaymentSummariesBatchAsync(
            long customerUserId,
            IEnumerable<string> orderCodes,
            CancellationToken cancellationToken = default) =>
            _orderRepository.GetPaymentSummariesBatchAsync(customerUserId, orderCodes, cancellationToken);

        public async Task<(int StatusCode, ApiResponse<SubmitOrderPaymentReferenceResponseDto> Response)> SubmitPaymentReferenceAsync(
            long customerUserId,
            string orderIdentifier,
            SubmitOrderPaymentReferenceRequestDto request,
            CancellationToken cancellationToken = default)
        {
            if (customerUserId <= 0)
            {
                return (401, ApiResponse<SubmitOrderPaymentReferenceResponseDto>.Fail("Invalid authenticated customer identity."));
            }

            if (string.IsNullOrWhiteSpace(orderIdentifier))
            {
                return (400, ApiResponse<SubmitOrderPaymentReferenceResponseDto>.Fail("Order identifier is required."));
            }

            string? normalizedMethod = null;
            if (!string.IsNullOrWhiteSpace(request?.PaymentMethod))
            {
                normalizedMethod = AgriPurchaseBilling.Application.Helpers.PaymentCalculationHelper.NormalizePaymentMethod(request.PaymentMethod);
                if (normalizedMethod == null)
                {
                    return (400, ApiResponse<SubmitOrderPaymentReferenceResponseDto>.Fail("Unsupported payment method. Allowed values are UPI or BankTransfer."));
                }
                if (string.Equals(normalizedMethod, "COD", StringComparison.OrdinalIgnoreCase))
                {
                    return (400, ApiResponse<SubmitOrderPaymentReferenceResponseDto>.Fail("Cash on Delivery orders do not accept online or bank transfer UTR submission."));
                }
            }

            string cleanRef = (request?.TransactionReference ?? string.Empty).Trim();
            var (isValidRef, refError) = AgriPurchaseBilling.Application.Helpers.PaymentCalculationHelper.ValidateTransactionReference(
                cleanRef,
                normalizedMethod);
            if (!isValidRef)
            {
                return (400, ApiResponse<SubmitOrderPaymentReferenceResponseDto>.Fail(refError ?? "Invalid UTR / transaction reference."));
            }

            DateTime txDate = request?.TransactionDate ?? DateTime.UtcNow;
            if (txDate > DateTime.UtcNow.AddDays(1))
            {
                return (400, ApiResponse<SubmitOrderPaymentReferenceResponseDto>.Fail("Transaction date cannot be in the future."));
            }

            if (request?.Amount is <= 0m)
            {
                return (400, ApiResponse<SubmitOrderPaymentReferenceResponseDto>.Fail("Payment amount must be greater than zero."));
            }

            string? clientReqId = string.IsNullOrWhiteSpace(request?.ClientRequestId)
                ? null
                : request!.ClientRequestId!.Trim();
            if (clientReqId != null && clientReqId.Length > 64)
            {
                return (400, ApiResponse<SubmitOrderPaymentReferenceResponseDto>.Fail("clientRequestId cannot exceed 64 characters."));
            }

            var (statusCode, errorMessage, data) = await _orderRepository.SubmitPaymentReferenceAsync(
                customerUserId,
                orderIdentifier.Trim(),
                normalizedMethod,
                cleanRef,
                txDate,
                request?.Amount,
                clientReqId,
                cancellationToken);

            if (statusCode != 200 || data == null)
            {
                return (statusCode == 200 ? 400 : statusCode,
                    ApiResponse<SubmitOrderPaymentReferenceResponseDto>.Fail(
                        errorMessage ?? "Order is not eligible for payment reference submission."));
            }

            string sellerLabel = string.IsNullOrWhiteSpace(data.Response.SellerType)
                ? "seller"
                : data.Response.SellerType!.ToLowerInvariant();
            string msg = data.Response.IsIdempotentReplay == true
                ? "Payment reference already processed (idempotent submission)."
                : $"Payment reference submitted successfully and is pending {sellerLabel} verification.";

            return (200, ApiResponse<SubmitOrderPaymentReferenceResponseDto>.Ok(data.Response, msg));
        }
    }
}

