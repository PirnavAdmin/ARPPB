using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public interface IMiddlemanVendorService
    {
        Task<MiddlemanVendorPageDto> GetVendorsAsync(long middlemanId, MiddlemanVendorQueryDto query);
        Task<MiddlemanVendorDto?> GetVendorByIdAsync(long middlemanId, string vendorId);
        Task<MiddlemanVendorDto> RegisterVendorAsync(long middlemanId, RegisterVendorRequest request);
        Task<MiddlemanVendorDto?> UpdateVendorAsync(long middlemanId, string vendorId, UpdateVendorRequest request);
        Task<bool> DeleteVendorAsync(long middlemanId, string vendorId);
        Task<MiddlemanVendorHistoryDto> GetVendorHistoryAsync(long middlemanId, string vendorId);

        Task<MiddlemanVendorSalePageDto> GetVendorSalesAsync(long middlemanId, MiddlemanVendorSaleQueryDto query);
        Task<MiddlemanVendorSaleDto?> GetVendorSaleByIdAsync(long middlemanId, string saleId);
        Task<MiddlemanVendorSaleDto> CreateVendorSaleAsync(long middlemanId, CreateMiddlemanVendorSaleRequest request);
        Task<MiddlemanVendorSaleDto?> UpdateVendorSaleAsync(long middlemanId, string saleId, CreateMiddlemanVendorSaleRequest request);
        Task<bool> DeleteVendorSaleAsync(long middlemanId, string saleId);
    }
}
