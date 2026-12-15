# LAB-05 Remediation — Khắc phục Unauthenticated Access (Defense-in-Depth)

Thư mục này chứa bản vá thực tế 2 lớp cho dịch vụ `crapi-workshop` nhằm khắc phục triệt để lỗ hổng **Unauthenticated Access (Challenge #14 / OWASP API2:2023)** mà không chỉnh sửa trực tiếp mã nguồn upstream trong `.runtime/crapi/`.

## Cấu trúc bản vá

1. **Lớp 1 — Vá trực tiếp tại View (`crapi/shop/views.py`):**
   - Bổ sung decorator `@jwt_auth_required` cho `OrderControlView.get` (`GET /workshop/api/shop/orders/{order_id}`) đồng bộ với `post`, `put` và `OrderDetailsView.get`.
   - Bổ sung kiểm tra quyền sở hữu (`if user != order.user: return 403 Forbidden`) để phân tách rõ **401 Unauthorized** (chưa xác thực) và **403 Forbidden** (đã xác thực nhưng truy cập đơn hàng người khác).
   - Khai báo allowlist tường minh (`authentication_classes = []`, `permission_classes = [AllowAny]`) cho `ReturnQRCodeView` để minh họa ngoại lệ công khai dưới chính sách Deny-by-Default.

2. **Lớp 2 — Xác thực tập trung Deny-by-Default (`utils/jwt.py` + `crapi_site/settings.py`):**
   - Xây dựng `CustomJWTAuthentication(BaseAuthentication)` với `authenticate_header()` trả về `"Bearer"` để DRF trả đúng **`HTTP 401 Unauthorized`** (thay vì `403`) khi thiếu hoặc sai token.
   - Xây dựng `IsJWTAuthenticated(BasePermission)` tương thích với model `crapi.user.models.User` tùy biến của crAPI (`UNAUTHENTICATED_USER = None`).
   - Cấu hình `DEFAULT_AUTHENTICATION_CLASSES` và `DEFAULT_PERMISSION_CLASSES` toàn cục trong `REST_FRAMEWORK` tại `crapi_site/settings.py`.

3. **Triển khai nhanh (`docker-compose.fix.yml` + `remediation.sh`):**
   - Mount chỉ-đọc (`:ro`) 3 file đã vá vào container `crapi-workshop` và tự động làm mới gateway `crapi-web`.

## Lệnh sử dụng

```bash
# 0. Khởi động nhanh các dịch vụ crAPI cần cho LAB-05 (nhẹ RAM cho máy ảo, bỏ chromadb/chatbot)
bash labs/05-unauthenticated-access/remediation/remediation.sh up-lite

# 1. Xem diff giữa mã nguồn gốc (Vulnerable) và bản vá (Patched)
bash labs/05-unauthenticated-access/remediation/remediation.sh diff

# 2. Áp dụng bản vá 2 lớp
bash labs/05-unauthenticated-access/remediation/remediation.sh apply

# 3. Kiểm tra trạng thái hiện tại (VULNERABLE hay PATCHED)
bash labs/05-unauthenticated-access/remediation/remediation.sh status

# 4. Chạy lại security test xác minh sau khi vá (kỳ vọng: 3 passed)
pytest tests/security/test_unauthenticated_access.py -v --tb=short

# 5. Khôi phục về bản crAPI gốc (Vulnerable) nếu cần tái hiện lại lỗi
bash labs/05-unauthenticated-access/remediation/remediation.sh revert
```
