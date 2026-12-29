using System;
using System.Collections.Generic;
using System.Data;
using System.Linq;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    public class MiddlemanLedgerService : IMiddlemanLedgerService
    {
        private readonly AppDbContext _context;
        private readonly VendorPortalDb _db;

        public MiddlemanLedgerService(AppDbContext context, VendorPortalDb db)
        {
            _context = context;
            _db = db;
        }

        public async Task<MiddlemanLedgerSummaryDto> GetSummaryAsync(long userId)
        {
            // Run stored procedure for COGS concurrently on pooled VendorPortalDb connection
            // while EF Core reads ledger entries & payment rows sequentially on _context.
            var dashboardMetricsTask = _db.QueryAsync(
                "CALL sp_MiddlemanGetDashboardMetrics(@p_middleman_id);",
                new (string, object?)[]
                {
                    ("p_middleman_id", userId)
                },
                reader => RowMapper.ReadFirstAsync<MiddlemanDashboardMetricsDto>(reader),
                System.Threading.CancellationToken.None);

            var entries = await MiddlemanSpHelper.ExecuteSpReaderAsync(
                _context,
                "sp_MiddlemanGetLedgerEntriesChronological",
                async reader =>
                {
                    var items = new List<MiddlemanLedger>();
                    while (await reader.ReadAsync())
                    {
                        items.Add(ReadLedgerRow(reader));
                    }
                    return items;
                },
                ("p_middleman_id", userId));

            // Load payments history for this middleman only if ledger entries exist
            var payments = entries.Count > 0
                ? await ReadPaymentHistoryFromSpAsync(userId, null, null)
                : new List<MiddlemanPayment>();

            var paymentsByLedgerId = payments
                .Where(p => p.LedgerId.HasValue && p.LedgerId.Value > 0)
                .GroupBy(p => p.LedgerId!.Value)
                .ToDictionary(g => g.Key, g => g.ToList());

            var paymentsByTxnId = payments
                .Where(p => !string.IsNullOrWhiteSpace(p.TransactionId))
                .GroupBy(p => p.TransactionId.Trim(), StringComparer.OrdinalIgnoreCase)
                .ToDictionary(g => g.Key, g => g.ToList(), StringComparer.OrdinalIgnoreCase);

            decimal runningBal = 0;
            var dtos = new List<MiddlemanLedgerDto>();

            foreach (var item in entries)
            {
                runningBal += (item.Debit - item.Credit);

                // Resolve payments history
                List<MiddlemanPayment> itemPayments = new();
                if (paymentsByLedgerId.TryGetValue(item.Id, out var byLedger))
                {
                    itemPayments = byLedger;
                }
                else if (!string.IsNullOrWhiteSpace(item.TransactionId) && paymentsByTxnId.TryGetValue(item.TransactionId.Trim(), out var byTxn))
                {
                    itemPayments = byTxn;
                }

                dtos.Add(MapLedgerEntry(item, itemPayments, runningBal));
            }

            // Display in reverse chronological order for table view (latest postings first)
            dtos.Reverse();

            // Calculate exact financial metrics matching the Ledger stat cards
            var totalPurchases = entries.Where(x => IsPayableCategory(x.PartyCategory)).Sum(x => x.Credit);
            var totalSales = entries.Where(x => IsReceivableCategory(x.PartyCategory)).Sum(x => x.Debit);
            var dashboardMetrics = await dashboardMetricsTask;
            var cogs = dashboardMetrics?.TotalCogs ?? 0m;
            var payables = dtos.Where(x => IsPayableCategory(x.PartyCategory)).Sum(x => x.OutstandingAmount);
            var receivables = dtos.Where(x => IsReceivableCategory(x.PartyCategory)).Sum(x => x.OutstandingAmount);
            var received = dtos.Where(x => IsReceivableCategory(x.PartyCategory)).Sum(x => x.SettledAmount);
            var paid = dtos.Where(x => IsPayableCategory(x.PartyCategory)).Sum(x => x.SettledAmount);
            var netPos = receivables - payables;
            var grossProfit = totalSales - cogs;

            var unpaidCount = dtos.Count(x => string.Equals(x.Status, "Unpaid", StringComparison.OrdinalIgnoreCase));
            var partiallyPaidCount = dtos.Count(x => string.Equals(x.Status, "Partially Paid", StringComparison.OrdinalIgnoreCase));
            var paidCount = dtos.Count(x => string.Equals(x.Status, "Paid", StringComparison.OrdinalIgnoreCase));

            return new MiddlemanLedgerSummaryDto
            {
                TotalPurchases = totalPurchases,
                TotalSales = totalSales,
                CostOfGoodsSold = cogs,
                TotalPayables = payables,
                TotalReceivables = receivables,
                AmountReceived = received,
                AmountPaid = paid,
                NetPosition = netPos,
                GrossProfit = grossProfit,
                UnpaidCount = unpaidCount,
                PartiallyPaidCount = partiallyPaidCount,
                PaidCount = paidCount,
                TotalEntries = dtos.Count,
                Entries = dtos
            };
        }

        private static bool IsPayableCategory(string? partyCategory) =>
            string.Equals(partyCategory, "Farmer", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(partyCategory, "Logistics", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(partyCategory, "Transporter", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(partyCategory, "Service Provider", StringComparison.OrdinalIgnoreCase);

        private static bool IsReceivableCategory(string? partyCategory) =>
            string.Equals(partyCategory, "Vendor", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(partyCategory, "Customer", StringComparison.OrdinalIgnoreCase);

        private static MiddlemanLedgerDto MapLedgerEntry(
            MiddlemanLedger item,
            IReadOnlyList<MiddlemanPayment> itemPayments,
            decimal runningBalance)
        {
            var isFarmer = string.Equals(item.PartyCategory, "Farmer", StringComparison.OrdinalIgnoreCase);
            var isPayable = IsPayableCategory(item.PartyCategory);
            var isLogistics = isPayable && !isFarmer;
            var total = item.Debit > 0 ? item.Debit : item.Credit;
            var settled = item.SettledAmount;
            var successfulPayments = itemPayments
                .Where(p => string.Equals(p.Status, "Successful", StringComparison.OrdinalIgnoreCase))
                .ToList();
            var paidFromHistory = successfulPayments.Sum(p => p.PaymentAmount);
            if (paidFromHistory > settled)
            {
                settled = paidFromHistory;
            }

            var isCancelled = string.Equals(item.Status, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                              string.Equals(item.Status, "Rejected", StringComparison.OrdinalIgnoreCase);
            var outstanding = isCancelled ? 0m : Math.Max(0, total - settled);
            var status = isCancelled
                ? item.Status
                : outstanding <= 0 && total > 0
                    ? "Paid"
                    : settled > 0
                        ? "Partially Paid"
                        : "Unpaid";
            var latestPayment = successfulPayments.LastOrDefault();
            var balanceLabel = status == "Paid"
                ? (isPayable ? "Paid" : "Received")
                : (isCancelled ? "Cancelled" : (isPayable ? "Payable Due" : "Receivable Due"));

            return new MiddlemanLedgerDto
            {
                Id = item.Id,
                LedgerId = string.IsNullOrEmpty(item.LedgerCode) ? $"LED-{item.Id:D4}" : item.LedgerCode,
                Date = item.Date.ToString("yyyy-MM-dd"),
                TransactionId = item.TransactionId,
                Category = !string.IsNullOrWhiteSpace(item.Category) ? item.Category : (isFarmer ? "Farmer Purchase" : (isLogistics ? "Logistics Expense" : "Sale")),
                Description = item.Description,
                PartyId = item.PartyId,
                PartyName = item.PartyName,
                PartyCategory = item.PartyCategory,
                SubLedgerGroup = isPayable ? "Payables" : "Receivables",
                BalanceLabel = balanceLabel,
                Debit = item.Debit,
                Credit = item.Credit,
                ProcessingExpenses = item.ProcessingExpenses,
                RunningBalance = runningBalance,
                SettledAmount = settled,
                OutstandingAmount = outstanding,
                ExpectedPaymentDate = item.ExpectedPaymentDate?.ToString("yyyy-MM-dd"),
                Status = status,
                PaymentMode = latestPayment?.PaymentMode
                    ?? (item.Description?.Contains("UPI") == true ? "UPI / IMPS" : (item.Description?.Contains("Cash") == true ? "Cash" : (item.Description?.Contains("Cheque") == true ? "Cheque" : "NEFT / RTGS"))),
                ReferenceNo = latestPayment?.ReferenceNo ?? item.TransactionId,
                PaymentHistory = itemPayments.Select(p => new MiddlemanPaymentDto
                {
                    Id = p.Id,
                    PaymentCode = p.PaymentCode,
                    LedgerId = p.LedgerId,
                    TransactionId = p.TransactionId,
                    PartyCategory = p.PartyCategory,
                    PartyId = p.PartyId,
                    PartyName = p.PartyName,
                    PaymentDirection = p.PaymentDirection,
                    OriginalAmount = p.OriginalAmount,
                    PaymentAmount = p.PaymentAmount,
                    TotalPaidAfter = p.TotalPaidAfter,
                    BalanceAfter = p.BalanceAfter,
                    PaymentMode = p.PaymentMode,
                    ReferenceNo = p.ReferenceNo,
                    Status = p.Status,
                    Notes = p.Notes,
                    PaymentDate = p.PaymentDate.ToString("yyyy-MM-dd HH:mm")
                }).ToList()
            };
        }

        public async Task<List<MiddlemanLedgerDto>> GetAllAsync(long userId)
        {
            var summary = await GetSummaryAsync(userId);
            return summary.Entries;
        }

        public async Task<MiddlemanLedgerDto?> GetByIdAsync(long id, long userId)
        {
            var item = await ReadLedgerEntryFromSpAsync(id, userId);
            if (item == null) return null;

            var txnId = item.TransactionId?.Trim();
            var payments = await ReadPaymentHistoryFromSpAsync(userId, txnId, item.Id);

            var matchedPayments = payments.Any(p => p.LedgerId == item.Id)
                ? payments.Where(p => p.LedgerId == item.Id).ToList()
                : payments;

            return MapLedgerEntry(item, matchedPayments, item.Debit - item.Credit);
        }

        public async Task<MiddlemanLedgerDto> CreateAsync(CreateLedgerEntryRequest request, long userId)
        {
            var code = $"LED-{DateTime.UtcNow:yyyyMMddHHmmss}-{Random.Shared.Next(10, 99)}";
            var date = DateTime.TryParse(request.Date, out var dt) ? dt : DateTime.UtcNow;
            DateTime? expDate = DateTime.TryParse(request.ExpectedPaymentDate, out var exp) ? exp : null;

            var debit = request.Debit ?? 0;
            var credit = request.Credit ?? 0;
            var total = debit > 0 ? debit : credit;
            var settled = request.SettledAmount ?? 0;
            var outstanding = request.OutstandingAmount ?? Math.Max(0, total - settled);
            var status = request.Status ?? (outstanding <= 0 && total > 0 ? "Paid" : (settled > 0 ? "Partially Paid" : "Pending"));

            var entity = await MiddlemanSpHelper.ExecuteSpReaderAsync(
                _context,
                "sp_MiddlemanCreateLedgerEntry",
                async reader => await reader.ReadAsync() ? ReadLedgerRow(reader) : null,
                ("p_middleman_id", userId),
                ("p_ledger_code", code),
                ("p_date", date.Date),
                ("p_transaction_id", request.TransactionId ?? $"TXN-{DateTime.UtcNow:yyyyMMdd}"),
                ("p_category", request.Category ?? (request.PartyCategory == "Farmer" ? "Farmer Purchase" : "Sale")),
                ("p_description", request.Description),
                ("p_party_id", request.PartyId),
                ("p_party_name", request.PartyName),
                ("p_party_category", request.PartyCategory),
                ("p_debit", debit),
                ("p_credit", credit),
                ("p_processing_expenses", request.ProcessingExpenses ?? 0m),
                ("p_settled_amount", settled),
                ("p_outstanding_amount", outstanding),
                ("p_expected_payment_date", expDate?.Date),
                ("p_status", status))
                ?? throw new InvalidOperationException("Failed to create ledger entry.");

            var isFarmer = string.Equals(entity.PartyCategory, "Farmer", StringComparison.OrdinalIgnoreCase);
            return new MiddlemanLedgerDto
            {
                Id = entity.Id,
                LedgerId = entity.LedgerCode,
                Date = entity.Date.ToString("yyyy-MM-dd"),
                TransactionId = entity.TransactionId,
                Category = entity.Category,
                Description = entity.Description,
                PartyId = entity.PartyId,
                PartyName = entity.PartyName,
                PartyCategory = entity.PartyCategory,
                SubLedgerGroup = isFarmer ? "Payables" : "Receivables",
                BalanceLabel = isFarmer ? "Payable Due" : "Receivable Due",
                Debit = entity.Debit,
                Credit = entity.Credit,
                ProcessingExpenses = entity.ProcessingExpenses,
                SettledAmount = entity.SettledAmount,
                OutstandingAmount = entity.OutstandingAmount,
                ExpectedPaymentDate = entity.ExpectedPaymentDate?.ToString("yyyy-MM-dd"),
                Status = entity.Status
            };
        }

        public async Task<MiddlemanLedgerDto?> UpdateAsync(long id, UpdateLedgerEntryRequest request, long userId)
        {
            DateTime? date = !string.IsNullOrWhiteSpace(request.Date) && DateTime.TryParse(request.Date, out var dt) ? dt.Date : null;
            DateTime? expDate = !string.IsNullOrWhiteSpace(request.ExpectedPaymentDate) && DateTime.TryParse(request.ExpectedPaymentDate, out var exp) ? exp.Date : null;

            var found = await MiddlemanSpHelper.ExecuteSpReaderAsync(
                _context,
                "sp_MiddlemanUpdateLedgerEntry",
                async reader => await reader.ReadAsync() && reader.GetInt64(0) > 0,
                ("p_id", id),
                ("p_middleman_id", userId),
                ("p_date", date),
                ("p_description", string.IsNullOrWhiteSpace(request.Description) ? null : request.Description),
                ("p_category", string.IsNullOrWhiteSpace(request.Category) ? null : request.Category),
                ("p_debit", request.Debit),
                ("p_credit", request.Credit),
                ("p_processing_expenses", request.ProcessingExpenses),
                ("p_settled_amount", request.SettledAmount),
                ("p_outstanding_amount", request.OutstandingAmount),
                ("p_expected_payment_date", expDate),
                ("p_status", string.IsNullOrWhiteSpace(request.Status) ? null : request.Status));

            if (!found) return null;

            return await GetByIdAsync(id, userId);
        }

        public async Task<bool> DeleteAsync(long id, long userId)
        {
            await MiddlemanSpHelper.ExecuteSpNonQueryAsync(
                _context,
                "sp_Middleman_DeleteLedgerEntry",
                ("p_middleman_id", userId),
                ("p_ledger_id", id));
            return true;
        }

        public async Task<MiddlemanLedgerDto?> SettleAsync(long id, SettleLedgerRequest? request, long userId)
        {
            var item = await ReadLedgerEntryFromSpAsync(id, userId);
            if (item == null) return null;

            if (string.Equals(item.Status, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(item.Status, "Rejected", StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidOperationException("Cancelled or rejected ledger entries cannot be settled.");
            }

            var isLogistics = IsPayableCategory(item.PartyCategory) &&
                              !string.Equals(item.PartyCategory, "Farmer", StringComparison.OrdinalIgnoreCase);
            if (isLogistics &&
                (string.IsNullOrWhiteSpace(item.PartyName) ||
                 string.Equals(item.PartyName.Trim(), "Unassigned", StringComparison.OrdinalIgnoreCase) ||
                 string.Equals(item.PartyName.Trim(), "Unspecified", StringComparison.OrdinalIgnoreCase)))
            {
                throw new InvalidOperationException("Transporter / Service Provider recipient must be identified before marking a logistics expense as paid.");
            }

            var total = item.Debit > 0 ? item.Debit : item.Credit;
            var currentOutstanding = Math.Max(0, total - item.SettledAmount);
            if (currentOutstanding <= 0)
            {
                var existingPayments = await ReadPaymentHistoryFromSpAsync(item.MiddlemanId, item.TransactionId, id);
                var ledgerPayments = existingPayments.Any(x => x.LedgerId == id)
                    ? existingPayments.Where(x => x.LedgerId == id).ToList()
                    : existingPayments;
                return MapLedgerEntry(item, ledgerPayments, 0m);
            }

            var settleAmt = (request?.Amount.HasValue == true && request.Amount.Value > 0)
                ? Math.Min(request.Amount.Value, currentOutstanding)
                : currentOutstanding;

            var paymentMode = string.IsNullOrWhiteSpace(request?.PaymentMode) ? "NEFT / RTGS" : request.PaymentMode.Trim();
            var notes = request?.Notes?.Trim() ?? string.Empty;
            var refNo = request?.ReferenceNo ?? request?.ReferenceId ?? $"UTR-{item.TransactionId ?? item.LedgerCode}-{DateTime.UtcNow:yyyyMMddHHmmss}";

            await MiddlemanSpHelper.ExecuteSpNonQueryAsync(
                _context,
                "sp_MiddlemanSettleLedgerEntry",
                ("p_entry_id", id),
                ("p_middleman_id", item.MiddlemanId > 0 ? item.MiddlemanId : userId),
                ("p_settle_amount", settleAmt),
                ("p_payment_mode", paymentMode),
                ("p_notes", notes),
                ("p_reference_no", refNo));

            item = await ReadLedgerEntryFromSpAsync(id, item.MiddlemanId > 0 ? item.MiddlemanId : userId);
            if (item == null)
            {
                return null;
            }

            // Sync payment settlement status to Farmer / Vendor / Customer portals
            if (!string.IsNullOrWhiteSpace(item.TransactionId))
            {
                var txnCode = item.TransactionId.Trim();
                if (string.Equals(item.PartyCategory, "Farmer", StringComparison.OrdinalIgnoreCase))
                {
                    try
                    {
                        var farmerSale = await _context.FarmerMySales
                            .FirstOrDefaultAsync(s => s.SaleCode == txnCode && s.IsActive);
                        if (farmerSale != null)
                        {
                            farmerSale.PaymentStatus = item.OutstandingAmount <= 0.001m
                                ? "Paid"
                                : (item.SettledAmount > 0m ? "Partially Paid" : "Pending");
                            farmerSale.UpdatedAt = DateTime.UtcNow;
                            await _context.SaveChangesAsync();
                        }
                    }
                    catch { }
                }
                else if (string.Equals(item.PartyCategory, "Vendor", StringComparison.OrdinalIgnoreCase))
                {
                    try
                    {
                        await _db.ProcAsync(
                            "sp_VM_SyncPaymentByTransactionId",
                            new (string, object?)[]
                            {
                                ("p_transaction_id", txnCode),
                                ("p_payment_delta", settleAmt),
                                ("p_payment_mode", paymentMode),
                                ("p_reference_no", refNo),
                                ("p_source_portal", "Middleman")
                            },
                            _ => Task.FromResult(0),
                            System.Threading.CancellationToken.None);
                    }
                    catch { }
                }
                else if (string.Equals(item.PartyCategory, "Customer", StringComparison.OrdinalIgnoreCase))
                {
                    try
                    {
                        var vpSale = await _context.VpSales
                            .FirstOrDefaultAsync(s => s.SaleCode == txnCode || s.OrderCode == txnCode);
                        if (vpSale != null)
                        {
                            vpSale.AmountReceived = item.SettledAmount;
                            vpSale.PaymentStatus = item.OutstandingAmount <= 0.001m
                                ? "Paid"
                                : (item.SettledAmount > 0m ? "Partial" : "Unpaid");
                            vpSale.UpdatedAt = DateTime.UtcNow;
                            await _context.SaveChangesAsync();
                        }
                    }
                    catch { }
                }
            }

            var payments = await ReadPaymentHistoryFromSpAsync(item.MiddlemanId, item.TransactionId, id);
            if (payments.Any(x => x.LedgerId == id))
            {
                payments = payments.Where(x => x.LedgerId == id).ToList();
            }

            return MapLedgerEntry(item, payments, 0m);
        }

        public async Task<List<MiddlemanPaymentDto>> GetPaymentHistoryAsync(long middlemanId, string? transactionId, long? ledgerId)
        {
            var list = await ReadPaymentHistoryFromSpAsync(middlemanId, transactionId, ledgerId);
            return list.Select(p => new MiddlemanPaymentDto
            {
                Id = p.Id,
                PaymentCode = p.PaymentCode,
                LedgerId = p.LedgerId,
                TransactionId = p.TransactionId,
                PartyCategory = p.PartyCategory,
                PartyId = p.PartyId,
                PartyName = p.PartyName,
                PaymentDirection = p.PaymentDirection,
                OriginalAmount = p.OriginalAmount,
                PaymentAmount = p.PaymentAmount,
                TotalPaidAfter = p.TotalPaidAfter,
                BalanceAfter = p.BalanceAfter,
                PaymentMode = p.PaymentMode,
                ReferenceNo = p.ReferenceNo,
                Status = p.Status,
                Notes = p.Notes,
                PaymentDate = p.PaymentDate.ToString("yyyy-MM-dd HH:mm")
            }).ToList();
        }

        private async Task<MiddlemanLedger?> ReadLedgerEntryFromSpAsync(long id, long middlemanId)
        {
            return await MiddlemanSpHelper.ExecuteSpReaderAsync(
                _context,
                "sp_MiddlemanGetLedgerEntryById",
                async reader => await reader.ReadAsync() ? ReadLedgerRow(reader) : null,
                ("p_id", id),
                ("p_middleman_id", middlemanId));
        }

        private async Task<List<MiddlemanPayment>> ReadPaymentHistoryFromSpAsync(long middlemanId, string? transactionId, long? ledgerId)
        {
            return await MiddlemanSpHelper.ExecuteSpReaderAsync(
                _context,
                "sp_MiddlemanGetPaymentHistory",
                async reader =>
                {
                    var items = new List<MiddlemanPayment>();
                    while (await reader.ReadAsync())
                    {
                        items.Add(ReadPaymentRow(reader));
                    }
                    return items;
                },
                ("p_middleman_id", middlemanId),
                ("p_transaction_id", string.IsNullOrWhiteSpace(transactionId) ? null : transactionId.Trim()),
                ("p_ledger_id", ledgerId.HasValue && ledgerId.Value > 0 ? ledgerId.Value : null));
        }

        private static MiddlemanLedger ReadLedgerRow(System.Data.Common.DbDataReader r)
        {
            string? OptStr(string col)
            {
                var i = r.GetOrdinal(col);
                return r.IsDBNull(i) ? null : r.GetString(i);
            }

            var expIdx = r.GetOrdinal("ExpectedPaymentDate");
            return new MiddlemanLedger
            {
                Id = r.GetInt64(r.GetOrdinal("Id")),
                MiddlemanId = r.GetInt64(r.GetOrdinal("MiddlemanId")),
                LedgerCode = OptStr("LedgerCode") ?? string.Empty,
                Date = r.GetDateTime(r.GetOrdinal("Date")),
                TransactionId = OptStr("TransactionId"),
                Category = OptStr("Category") ?? string.Empty,
                Description = OptStr("Description"),
                PartyId = OptStr("PartyId"),
                PartyName = OptStr("PartyName"),
                PartyCategory = OptStr("PartyCategory") ?? string.Empty,
                Debit = r.GetDecimal(r.GetOrdinal("Debit")),
                Credit = r.GetDecimal(r.GetOrdinal("Credit")),
                ProcessingExpenses = r.GetDecimal(r.GetOrdinal("ProcessingExpenses")),
                SettledAmount = r.GetDecimal(r.GetOrdinal("SettledAmount")),
                OutstandingAmount = r.GetDecimal(r.GetOrdinal("OutstandingAmount")),
                ExpectedPaymentDate = r.IsDBNull(expIdx) ? null : r.GetDateTime(expIdx),
                Status = OptStr("Status") ?? "Pending",
                CreatedAt = r.GetDateTime(r.GetOrdinal("CreatedAt")),
                UpdatedAt = r.GetDateTime(r.GetOrdinal("UpdatedAt"))
            };
        }

        private static MiddlemanPayment ReadPaymentRow(System.Data.Common.DbDataReader r)
        {
            string? OptStr(string col)
            {
                var i = r.GetOrdinal(col);
                return r.IsDBNull(i) ? null : r.GetString(i);
            }

            var ledgerIdx = r.GetOrdinal("LedgerId");
            return new MiddlemanPayment
            {
                Id = r.GetInt64(r.GetOrdinal("Id")),
                MiddlemanId = r.GetInt64(r.GetOrdinal("MiddlemanId")),
                PaymentCode = OptStr("PaymentCode") ?? string.Empty,
                LedgerId = r.IsDBNull(ledgerIdx) ? null : r.GetInt64(ledgerIdx),
                TransactionId = OptStr("TransactionId") ?? string.Empty,
                PartyCategory = OptStr("PartyCategory") ?? string.Empty,
                PartyId = OptStr("PartyId"),
                PartyName = OptStr("PartyName") ?? string.Empty,
                PaymentDirection = OptStr("PaymentDirection") ?? "Paid",
                OriginalAmount = r.GetDecimal(r.GetOrdinal("OriginalAmount")),
                PaymentAmount = r.GetDecimal(r.GetOrdinal("PaymentAmount")),
                TotalPaidAfter = r.GetDecimal(r.GetOrdinal("TotalPaidAfter")),
                BalanceAfter = r.GetDecimal(r.GetOrdinal("BalanceAfter")),
                PaymentMode = OptStr("PaymentMode") ?? "NEFT / RTGS",
                ReferenceNo = OptStr("ReferenceNo"),
                Status = OptStr("Status") ?? "Successful",
                Notes = OptStr("Notes"),
                PaymentDate = r.GetDateTime(r.GetOrdinal("PaymentDate")),
                CreatedAt = r.GetDateTime(r.GetOrdinal("CreatedAt"))
            };
        }
    }
}
