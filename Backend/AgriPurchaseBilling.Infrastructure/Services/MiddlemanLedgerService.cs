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

            var entries = await _context.MiddlemanLedgers
                .AsNoTracking()
                .Where(x => x.MiddlemanId == userId)
                .OrderBy(x => x.Date)
                .ThenBy(x => x.Id)
                .ToListAsync();

            // Load payments history for this middleman only if ledger entries exist
            var payments = entries.Count > 0
                ? await _context.MiddlemanPayments
                    .AsNoTracking()
                    .Where(x => x.MiddlemanId == userId)
                    .OrderBy(x => x.PaymentDate)
                    .ThenBy(x => x.Id)
                    .ToListAsync()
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
            var totalPurchases = entries.Where(x => string.Equals(x.PartyCategory, "Farmer", StringComparison.OrdinalIgnoreCase)).Sum(x => x.Credit);
            var totalSales = entries.Where(x => !string.Equals(x.PartyCategory, "Farmer", StringComparison.OrdinalIgnoreCase)).Sum(x => x.Debit);
            var dashboardMetrics = await dashboardMetricsTask;
            var cogs = dashboardMetrics?.TotalCogs ?? 0m;
            var payables = dtos.Where(x => x.PartyCategory == "Farmer").Sum(x => x.OutstandingAmount);
            var receivables = dtos.Where(x => x.PartyCategory != "Farmer").Sum(x => x.OutstandingAmount);
            var received = dtos.Where(x => x.PartyCategory != "Farmer").Sum(x => x.SettledAmount);
            var paid = dtos.Where(x => x.PartyCategory == "Farmer").Sum(x => x.SettledAmount);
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

        private static MiddlemanLedgerDto MapLedgerEntry(
            MiddlemanLedger item,
            IReadOnlyList<MiddlemanPayment> itemPayments,
            decimal runningBalance)
        {
            var isFarmer = string.Equals(item.PartyCategory, "Farmer", StringComparison.OrdinalIgnoreCase);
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

            var outstanding = Math.Max(0, total - settled);
            var status = outstanding <= 0 && total > 0
                ? "Paid"
                : settled > 0
                    ? "Partially Paid"
                    : "Unpaid";
            var latestPayment = successfulPayments.LastOrDefault();
            var balanceLabel = status == "Paid"
                ? (isFarmer ? "Paid" : "Received")
                : (isFarmer ? "Payable Due" : "Receivable Due");

            return new MiddlemanLedgerDto
            {
                Id = item.Id,
                LedgerId = string.IsNullOrEmpty(item.LedgerCode) ? $"LED-{item.Id:D4}" : item.LedgerCode,
                Date = item.Date.ToString("yyyy-MM-dd"),
                TransactionId = item.TransactionId,
                Category = !string.IsNullOrWhiteSpace(item.Category) ? item.Category : (isFarmer ? "Farmer Purchase" : "Sale"),
                Description = item.Description,
                PartyId = item.PartyId,
                PartyName = item.PartyName,
                PartyCategory = item.PartyCategory,
                SubLedgerGroup = isFarmer ? "Payables" : "Receivables",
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
            var item = await _context.MiddlemanLedgers
                .AsNoTracking()
                .FirstOrDefaultAsync(x => x.Id == id && x.MiddlemanId == userId);

            if (item == null) return null;

            var txnId = item.TransactionId?.Trim();
            var payments = await _context.MiddlemanPayments
                .AsNoTracking()
                .Where(p =>
                    p.MiddlemanId == userId &&
                    (p.LedgerId == item.Id ||
                     (!string.IsNullOrEmpty(txnId) && p.TransactionId == txnId)))
                .OrderBy(p => p.PaymentDate)
                .ThenBy(p => p.Id)
                .ToListAsync();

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

            var entity = new MiddlemanLedger
            {
                MiddlemanId = userId,
                LedgerCode = code,
                Date = date,
                TransactionId = request.TransactionId ?? $"TXN-{DateTime.UtcNow:yyyyMMdd}",
                Category = request.Category ?? (request.PartyCategory == "Farmer" ? "Farmer Purchase" : "Sale"),
                Description = request.Description,
                PartyId = request.PartyId,
                PartyName = request.PartyName,
                PartyCategory = request.PartyCategory,
                Debit = debit,
                Credit = credit,
                ProcessingExpenses = request.ProcessingExpenses ?? 0,
                SettledAmount = settled,
                OutstandingAmount = outstanding,
                ExpectedPaymentDate = expDate,
                Status = status,
                CreatedAt = DateTime.UtcNow,
                UpdatedAt = DateTime.UtcNow
            };

            _context.MiddlemanLedgers.Add(entity);
            await _context.SaveChangesAsync();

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
            var item = await _context.MiddlemanLedgers
                .FirstOrDefaultAsync(x => x.Id == id && x.MiddlemanId == userId);

            if (item == null) return null;

            if (!string.IsNullOrWhiteSpace(request.Date) && DateTime.TryParse(request.Date, out var dt))
                item.Date = dt;
            if (!string.IsNullOrWhiteSpace(request.Description))
                item.Description = request.Description;
            if (!string.IsNullOrWhiteSpace(request.Category))
                item.Category = request.Category;
            if (request.Debit.HasValue)
                item.Debit = request.Debit.Value;
            if (request.Credit.HasValue)
                item.Credit = request.Credit.Value;
            if (request.ProcessingExpenses.HasValue)
                item.ProcessingExpenses = request.ProcessingExpenses.Value;
            if (request.SettledAmount.HasValue)
                item.SettledAmount = request.SettledAmount.Value;
            if (request.OutstandingAmount.HasValue)
                item.OutstandingAmount = request.OutstandingAmount.Value;
            if (!string.IsNullOrWhiteSpace(request.ExpectedPaymentDate) && DateTime.TryParse(request.ExpectedPaymentDate, out var exp))
                item.ExpectedPaymentDate = exp;
            if (!string.IsNullOrWhiteSpace(request.Status))
                item.Status = request.Status;

            item.UpdatedAt = DateTime.UtcNow;
            await _context.SaveChangesAsync();

            return await GetByIdAsync(id, userId);
        }

        public async Task<MiddlemanLedgerDto?> SettleAsync(long id, SettleLedgerRequest? request, long userId)
        {
            var item = await _context.MiddlemanLedgers
                .FirstOrDefaultAsync(x => x.Id == id && x.MiddlemanId == userId);

            if (item == null) return null;

            var total = item.Debit > 0 ? item.Debit : item.Credit;
            var currentOutstanding = Math.Max(0, total - item.SettledAmount);
            if (currentOutstanding <= 0)
            {
                var existingPayments = await _context.MiddlemanPayments
                    .AsNoTracking()
                    .Where(x =>
                        x.MiddlemanId == item.MiddlemanId &&
                        (x.LedgerId == id ||
                         (!string.IsNullOrWhiteSpace(item.TransactionId) && x.TransactionId == item.TransactionId)))
                    .OrderBy(x => x.PaymentDate)
                    .ThenBy(x => x.Id)
                    .ToListAsync();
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

            await _context.Database.ExecuteSqlRawAsync(
                "CALL sp_MiddlemanSettleLedgerEntry({0}, {1}, {2}, {3}, {4}, {5})",
                id, item.MiddlemanId > 0 ? item.MiddlemanId : userId, settleAmt, paymentMode, notes, refNo);

            await _context.Entry(item).ReloadAsync();
            if (_context.Entry(item).State == EntityState.Detached)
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
                        var conn = _context.Database.GetDbConnection();
                        bool openedHere = conn.State != ConnectionState.Open;
                        if (openedHere) await conn.OpenAsync();
                        try
                        {
                            await using var cmd = conn.CreateCommand();
                            cmd.Transaction = _context.Database.CurrentTransaction?.GetDbTransaction();
                            var vendorPayStatus = item.OutstandingAmount <= 0.001m
                                ? "Paid"
                                : (item.SettledAmount > 0m ? "Partially Paid" : "Pending");
                            cmd.CommandText = @"
                                UPDATE vendor_middleman_purchases
                                SET DueAmount = @due,
                                    PaymentStatus = @st
                                WHERE PurchaseCode = @code;";
                            var p1 = cmd.CreateParameter(); p1.ParameterName = "@due"; p1.Value = item.OutstandingAmount; cmd.Parameters.Add(p1);
                            var p2 = cmd.CreateParameter(); p2.ParameterName = "@st"; p2.Value = vendorPayStatus; cmd.Parameters.Add(p2);
                            var p3 = cmd.CreateParameter(); p3.ParameterName = "@code"; p3.Value = txnCode; cmd.Parameters.Add(p3);
                            await cmd.ExecuteNonQueryAsync();
                        }
                        finally
                        {
                            if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
                        }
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

            var payments = await _context.MiddlemanPayments
                .AsNoTracking()
                .Where(x =>
                    x.MiddlemanId == item.MiddlemanId &&
                    (x.LedgerId == id ||
                     (!string.IsNullOrWhiteSpace(item.TransactionId) && x.TransactionId == item.TransactionId)))
                .OrderBy(x => x.PaymentDate)
                .ThenBy(x => x.Id)
                .ToListAsync();
            if (payments.Any(x => x.LedgerId == id))
            {
                payments = payments.Where(x => x.LedgerId == id).ToList();
            }

            return MapLedgerEntry(item, payments, 0m);
        }

        public async Task<List<MiddlemanPaymentDto>> GetPaymentHistoryAsync(long middlemanId, string? transactionId, long? ledgerId)
        {
            var query = _context.MiddlemanPayments.AsNoTracking()
                .Where(x => x.MiddlemanId == middlemanId);

            if (!string.IsNullOrWhiteSpace(transactionId))
            {
                query = query.Where(x => x.TransactionId == transactionId);
            }
            else if (ledgerId.HasValue && ledgerId.Value > 0)
            {
                query = query.Where(x => x.LedgerId == ledgerId.Value);
            }

            var list = await query.OrderBy(x => x.PaymentDate).ThenBy(x => x.Id).ToListAsync();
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

        private async Task EnsureSeedDataAsync(long userId)
        {
            var count = await _context.MiddlemanLedgers.CountAsync(x => x.MiddlemanId == userId);
            if (count > 0)
            {
                // Ensure existing rows have settled_amount and outstanding_amount populated if they are 0
                var zeroSettled = await _context.MiddlemanLedgers
                    .Where(x => x.MiddlemanId == userId && x.SettledAmount == 0 && x.OutstandingAmount == 0)
                    .ToListAsync();

                if (zeroSettled.Count > 0)
                {
                    foreach (var z in zeroSettled)
                    {
                        var total = z.Debit > 0 ? z.Debit : z.Credit;
                        if (string.Equals(z.Status, "Paid", StringComparison.OrdinalIgnoreCase))
                        {
                            z.SettledAmount = total;
                            z.OutstandingAmount = 0;
                        }
                        else if (string.Equals(z.Status, "Partially Paid", StringComparison.OrdinalIgnoreCase))
                        {
                            // Map matching seed values
                            if (z.LedgerCode == "LED-0001") { z.SettledAmount = 2179000; z.OutstandingAmount = 175000; }
                            else if (z.LedgerCode == "LED-0002") { z.SettledAmount = 933000; z.OutstandingAmount = 450000; }
                            else if (z.LedgerCode == "LED-0004") { z.SettledAmount = 321000; z.OutstandingAmount = 35000; }
                            else if (z.LedgerCode == "LED-0005") { z.SettledAmount = 75000; z.OutstandingAmount = 320000; }
                            else if (z.LedgerCode == "LED-0006") { z.SettledAmount = 335000; z.OutstandingAmount = 60000; }
                            else if (z.LedgerCode == "LED-0007") { z.SettledAmount = 172500; z.OutstandingAmount = 110000; }
                            else if (z.LedgerCode == "LED-0008") { z.SettledAmount = 438000; z.OutstandingAmount = 240000; }
                            else if (z.LedgerCode == "LED-0010") { z.SettledAmount = 259500; z.OutstandingAmount = 280000; }
                            else { z.SettledAmount = Math.Round(total * 0.75m, 2); z.OutstandingAmount = total - z.SettledAmount; }
                        }
                        else
                        {
                            if (z.LedgerCode == "LED-0008") { z.SettledAmount = 438000; z.OutstandingAmount = 240000; }
                            else if (z.LedgerCode == "LED-0010") { z.SettledAmount = 259500; z.OutstandingAmount = 280000; }
                            else { z.SettledAmount = 0; z.OutstandingAmount = total; }
                        }
                    }
                    await _context.SaveChangesAsync();
                }
                return;
            }

            var seeds = new List<MiddlemanLedger>
            {
                new()
                {
                    MiddlemanId = userId,
                    LedgerCode = "LED-0001",
                    Date = new DateTime(2026, 10, 12),
                    TransactionId = "PUR-0001",
                    Category = "Farmer Purchase",
                    Description = "Purchase of 120 Qtl Teja Chilli from M. Chenna Reddy",
                    PartyId = "FAR-0001",
                    PartyName = "M. Chenna Reddy",
                    PartyCategory = "Farmer",
                    Debit = 0,
                    Credit = 2354000,
                    SettledAmount = 2179000,
                    OutstandingAmount = 175000,
                    ExpectedPaymentDate = new DateTime(2026, 10, 25),
                    Status = "Partially Paid"
                },
                new()
                {
                    MiddlemanId = userId,
                    LedgerCode = "LED-0002",
                    Date = new DateTime(2026, 10, 16),
                    TransactionId = "SAL-0001",
                    Category = "Vendor Sale",
                    Description = "Sale of 60 Qtl Teja Chilli to Annapurna Spices & Exports",
                    PartyId = "VEN-0002",
                    PartyName = "Annapurna Spices & Exports Corp",
                    PartyCategory = "Vendor",
                    Debit = 1383000,
                    Credit = 0,
                    SettledAmount = 933000,
                    OutstandingAmount = 450000,
                    ExpectedPaymentDate = new DateTime(2026, 10, 31),
                    Status = "Partially Paid"
                },
                new()
                {
                    MiddlemanId = userId,
                    LedgerCode = "LED-0003",
                    Date = new DateTime(2026, 10, 18),
                    TransactionId = "PUR-0002",
                    Category = "Farmer Purchase",
                    Description = "Purchase of 250 Qtl BPT 5204 Paddy from B. Srinivasulu",
                    PartyId = "FAR-0002",
                    PartyName = "B. Srinivasulu",
                    PartyCategory = "Farmer",
                    Debit = 0,
                    Credit = 598500,
                    SettledAmount = 598500,
                    OutstandingAmount = 0,
                    ExpectedPaymentDate = new DateTime(2026, 11, 2),
                    Status = "Paid"
                },
                new()
                {
                    MiddlemanId = userId,
                    LedgerCode = "LED-0004",
                    Date = new DateTime(2026, 10, 20),
                    TransactionId = "CUS-SAL-0001",
                    Category = "Customer Sale",
                    Description = "Sale of 15 Qtl Chilli to Raju Kirana & Agro Stores",
                    PartyId = "CUS-0001",
                    PartyName = "Raju Kirana & Agro Stores",
                    PartyCategory = "Customer",
                    Debit = 356000,
                    Credit = 0,
                    SettledAmount = 321000,
                    OutstandingAmount = 35000,
                    ExpectedPaymentDate = new DateTime(2026, 11, 3),
                    Status = "Partially Paid"
                },
                new()
                {
                    MiddlemanId = userId,
                    LedgerCode = "LED-0005",
                    Date = new DateTime(2026, 10, 21),
                    TransactionId = "SAL-0002",
                    Category = "Vendor Sale",
                    Description = "Sale of 140 Qtl BPT Paddy to Kaveri Modern Rice Millers",
                    PartyId = "VEN-0001",
                    PartyName = "Kaveri Modern Rice Millers Ltd",
                    PartyCategory = "Vendor",
                    Debit = 395000,
                    Credit = 0,
                    SettledAmount = 75000,
                    OutstandingAmount = 320000,
                    ExpectedPaymentDate = new DateTime(2026, 11, 4),
                    Status = "Partially Paid"
                },
                new()
                {
                    MiddlemanId = userId,
                    LedgerCode = "LED-0006",
                    Date = new DateTime(2026, 10, 22),
                    TransactionId = "PUR-0003",
                    Category = "Farmer Purchase",
                    Description = "Purchase of 180 Qtl Maize from G. Rama Krishna",
                    PartyId = "FAR-0003",
                    PartyName = "G. Rama Krishna",
                    PartyCategory = "Farmer",
                    Debit = 0,
                    Credit = 395000,
                    SettledAmount = 335000,
                    OutstandingAmount = 60000,
                    ExpectedPaymentDate = new DateTime(2026, 11, 5),
                    Status = "Partially Paid"
                },
                new()
                {
                    MiddlemanId = userId,
                    LedgerCode = "LED-0007",
                    Date = new DateTime(2026, 10, 26),
                    TransactionId = "SAL-0003",
                    Category = "Vendor Sale",
                    Description = "Sale of 110 Qtl Maize to Godavari Feeds",
                    PartyId = "VEN-0003",
                    PartyName = "Godavari Feeds & Agro Commodities",
                    PartyCategory = "Vendor",
                    Debit = 282500,
                    Credit = 0,
                    SettledAmount = 172500,
                    OutstandingAmount = 110000,
                    ExpectedPaymentDate = new DateTime(2026, 11, 10),
                    Status = "Partially Paid"
                },
                new()
                {
                    MiddlemanId = userId,
                    LedgerCode = "LED-0008",
                    Date = new DateTime(2026, 10, 28),
                    TransactionId = "PUR-0004",
                    Category = "Farmer Purchase",
                    Description = "Purchase of 90 Qtl Bunny Cotton from K. Tirupathi Rao",
                    PartyId = "FAR-0004",
                    PartyName = "K. Tirupathi Rao",
                    PartyCategory = "Farmer",
                    Debit = 0,
                    Credit = 678000,
                    SettledAmount = 438000,
                    OutstandingAmount = 240000,
                    ExpectedPaymentDate = new DateTime(2026, 11, 10),
                    Status = "Pending"
                },
                new()
                {
                    MiddlemanId = userId,
                    LedgerCode = "LED-0009",
                    Date = new DateTime(2026, 10, 29),
                    TransactionId = "CUS-SAL-0002",
                    Category = "Customer Sale",
                    Description = "Sale of 40 Qtl Groundnut to Balaji Grain & Oil Mart",
                    PartyId = "CUS-0002",
                    PartyName = "Balaji Grain & Oil Mart",
                    PartyCategory = "Customer",
                    Debit = 320500,
                    Credit = 0,
                    SettledAmount = 320500,
                    OutstandingAmount = 0,
                    ExpectedPaymentDate = new DateTime(2026, 11, 12),
                    Status = "Paid"
                },
                new()
                {
                    MiddlemanId = userId,
                    LedgerCode = "LED-0010",
                    Date = new DateTime(2026, 11, 1),
                    TransactionId = "SAL-0004",
                    Category = "Vendor Sale",
                    Description = "Sale of 60 Qtl Cotton to Deccan Cotton Ginning Mills",
                    PartyId = "VEN-0004",
                    PartyName = "Deccan Cotton Ginning & Pressing Mills",
                    PartyCategory = "Vendor",
                    Debit = 539500,
                    Credit = 0,
                    SettledAmount = 259500,
                    OutstandingAmount = 280000,
                    ExpectedPaymentDate = new DateTime(2026, 11, 15),
                    Status = "Pending"
                }
            };

            try
            {
                _context.MiddlemanLedgers.AddRange(seeds);
                await _context.SaveChangesAsync();
            }
            catch
            {
                // Ignore seed collision
            }
        }
    }
}
