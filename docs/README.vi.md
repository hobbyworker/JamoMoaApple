<p align="center"><img src="../.github/icon.png" width="128" height="128" alt="Nối Dấu"></p>

<h1 align="center">Nối Dấu — chuẩn hóa tên tệp trên macOS</h1>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-0A84FF?logo=apple&logoColor=white">
  <img alt="Universal: Apple Silicon + Intel" src="https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-5E5CE6">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <a href="../LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-yellow"></a>
</p>

<p align="center"><a href="https://jamomoa.hobbyworker.me/vi/">Trang web</a> · <a href="https://hobbyworker.me/vi/projects/jamomoa/">Blog</a> · <a href="mailto:support@hobbyworker.me">Liên hệ</a></p>

<p align="center"><a href="../README.md">English</a> · <a href="README.ko.md">한국어</a> · <a href="README.ja.md">日本語</a> · <b>Tiếng Việt</b></p>

macOS lưu tên tệp tiếng Việt ở dạng các dấu tách rời khỏi chữ (NFD). Khi chuyển những tệp đó sang hệ điều
hành hoặc dịch vụ khác, tên bị vỡ dấu, hoặc không còn khớp khi tìm kiếm và sắp xếp. Nối Dấu ghép các tên đó
về dạng liền (NFC), đổi tên ngay tại chỗ.

Cho bạn xem trước, rồi mới thay đổi. Kéo thả chỉ tạo ra một danh sách, và không có gì trên đĩa thay đổi cho
đến khi bạn bấm Ghép. Không chỉ dấu tiếng Việt (ế = e + U+0302 + U+0301) — chữ Hàn (한 = ㅎ + ㅏ + ㄴ) và dấu
đục tiếng Nhật (が = か + U+3099) cũng được xử lý theo cùng một cách.

Mã nguồn trong kho này theo giấy phép MIT. Một vài phần của ứng dụng phát hành không có ở đây — biểu tượng,
một thẻ trong cửa sổ Cài đặt và phần cập nhật.

## Tính năng

- **Chuyển đổi thủ công** — thả tệp hoặc thư mục, ứng dụng duyệt vào tận bên trong và liệt kê mọi mục kèm
  trạng thái (đã tách · đã ghép · thông thường); chỉ những hàng bạn bấm mới được ghép hoặc tách
- **Thư mục tự động** — tệp mới vào thư mục bạn đã thêm sẽ được ghép tự động. Thư mục được nhớ bằng dấu
  trang có phạm vi bảo mật, nên vẫn còn sau khi mở lại ứng dụng
- **Nén** — tạo tệp zip có tên hiển thị đúng cả trên Windows: tên bên trong ở dạng đã ghép và được đánh dấu UTF-8,
  ký tự Windows không cho phép được thay bằng `_`, và không kèm `.DS_Store` cùng các tệp tương tự. Tệp gốc vẫn
  giữ nguyên
- **Dịch vụ trong Finder** — Ghép · Tách · Mở · Nén từ menu Dịch vụ khi bấm chuột phải
- **Phím tắt (Shortcuts)** — Ghép tệp · Tách tệp · Ghép văn bản · Tách văn bản
- Danh sách kiểu Finder (cột, sắp xếp, chọn nhiều hàng), các nút thao tác nhanh do bạn chọn trên từng hàng,
  và thanh tùy chọn nhanh ở cuối mỗi cửa sổ
- Đổi tên không bao giờ ghi đè lên mục khác, Ghép và Tách hoàn tác lẫn nhau, và những mục không đọc được sẽ
  được báo lại chứ không bị bỏ qua (→ [Cách ứng dụng xử lý tệp](#cách-ứng-dụng-xử-lý-tệp))
- Ứng dụng trên thanh menu, mở khi đăng nhập, tùy chọn biểu tượng trên Dock, phím tắt toàn cục, xuất · nhập ·
  đặt lại cài đặt, sáng và tối, bốn ngôn ngữ (Anh, Hàn, Nhật, Việt)

## Cách ứng dụng xử lý tệp

Đổi tên là việc duy nhất Nối Dấu làm trên đĩa. Ứng dụng không đọc hay sửa nội dung tệp, cũng không xóa hay di chuyển
gì. Nén chỉ tạo một tệp zip mới, còn tệp gốc vẫn giữ nguyên.

- **Không ghi đè lên mục khác.** Khi tên mới đã thuộc về một mục khác, chỉ riêng lần đổi tên đó thất bại và cả hai mục
  vẫn nguyên như cũ. Trên APFS, việc kiểm tra và đổi tên là một lời gọi duy nhất (`renamex_np` với `RENAME_EXCL`); trên
  ổ đĩa không có lời gọi đó, ứng dụng kiểm tra trước rồi mới đổi tên
- **Ghép và Tách hoàn tác lẫn nhau.** Các dạng chuẩn hóa tiêu chuẩn (NFC, NFD) thay hẳn một số ký tự bằng ký tự khác,
  và khi đó không thể đổi lại — chữ Hán dạng cũ trong tên người Nhật (chữ Hán tương thích), ký hiệu ôm (Ω). Nối Dấu giữ
  nguyên những ký tự đó và chỉ ghép hoặc tách phần còn lại của tên
- **Tệp tải về vẫn được kiểm tra khi mở lần đầu, kể cả sau khi đổi tên.** macOS đánh dấu những tệp lấy từ internet, và
  khi một ứng dụng như thế này đổi tên tệp thì dấu đó mất đi. Nối Dấu đặt dấu trở lại — từ đó dấu ghi JamoMoa là ứng
  dụng đã tải tệp. Những tệp vốn không có dấu, chẳng hạn một script bạn tự viết, sẽ không bị đánh dấu
- **Những mục không đọc được sẽ được báo lại chứ không bị bỏ qua**

### Ổ đĩa không phải đĩa của máy Mac

Có những ổ đĩa tự quyết định tên được lưu ở dạng nào. Ứng dụng chỉ báo điều này, ngay trong cửa sổ, khi bạn đang làm
việc với tên trên ổ đĩa như vậy.

| Ổ đĩa | macOS lưu tên ở đó thế nào | Nối Dấu làm gì |
|---|---|---|
| APFS | Đúng như đã ghi | Ghép · Tách |
| exFAT · FAT (USB, thẻ SD), thư mục chia sẻ SMB (NAS), UDF | Luôn lưu ở dạng đã ghép, luôn hiển thị ở dạng đã tách | Tên của tệp do máy Mac này đưa vào vốn đã ở dạng ghép. Ghép sẽ lưu lại tên ở dạng ghép (tên đã ghép sẵn thì không đổi); không thể Tách, và thư mục tự động để nguyên các tên |
| Mac OS Extended (HFS+) | Luôn lưu ở dạng đã tách | Không thể ghép tên ở đó. Sao chép tệp sang đĩa của máy Mac thì có thể ghép tên của bản sao |
| Thư mục chia sẻ NFS | Đúng như đã ghi — và dạng ghép với dạng tách của một tên là hai tên khác nhau | Xem bên dưới |
| Loại khác — trình điều khiển NTFS của hãng khác (Paragon, Tuxera), FUSE, WebDAV | Tùy từng ổ đĩa. Ở nơi mà dạng ghép và dạng tách của một tên dẫn đến cùng một tệp, có ổ đĩa xóa luôn tệp đó khi chỉ đổi dạng của tên | Để nguyên các tên (xem bên dưới) |

**Tên do thiết bị khác lưu ở dạng tách trên exFAT, FAT hoặc SMB.** Trên macOS 27, Ghép sẽ lưu lại tên như vậy trên exFAT ở
dạng ghép; thư mục chia sẻ từ đĩa của một máy Mac khác cũng vậy. Trên FAT và hầu hết thư mục chia sẻ SMB (NAS, Windows),
máy Mac này không truy cập được tên đó nên Ghép sẽ thất bại. Trên NAS coi hai dạng là cùng một tên, và trên exFAT với
macOS 26 trở về trước, tên có thể vẫn ở dạng tách dù được hiển thị là đã ghép. Hãy đổi tên như vậy trên Windows hoặc trên thiết bị chứa
ổ đĩa đó.

**Thư mục chia sẻ NFS.** Trên NFS, macOS tìm tệp theo tên ở dạng tách. Vì vậy sau khi ghép tên, tệp vẫn còn đó và
Windows, Linux đọc đúng tên — nhưng tệp có thể không hiện trong Finder trên máy Mac này, và dù có hiện thì Finder cùng
hầu hết ứng dụng cũng không mở được. Cửa sổ Chuyển đổi thủ công báo điều này trước khi bạn ghép, còn thư mục tự động,
dịch vụ trong Finder và Phím tắt thì để nguyên những tên như vậy. Hãy đưa thư mục chứa tệp đã ghép tên vào cửa sổ Chuyển
đổi thủ công rồi tách tên ở đó: tệp sẽ mở lại được. Nếu kết nối thư mục chia sẻ với tùy chọn gắn `nfc` (`mount -o nfc`; để
luôn dùng, thêm `nfs.client.mount.options = nfc` vào `/etc/nfs.conf` — xem `man mount_nfs`), macOS sẽ gửi tên ở dạng ghép,
nên tệp có tên đã ghép cũng mở được trên máy Mac này. Nhưng khi đó những tên lưu ở dạng tách trên máy chủ sẽ không hiện
trên máy Mac này, nên hãy ghép chúng trước khi kết nối theo cách đó.

**Ổ đĩa loại khác.** Ở nơi mà cả hai dạng của một tên dẫn đến cùng một tệp, đổi từ dạng này sang dạng kia là chuyển tệp
đè lên chính nó — và có ổ đĩa xóa tệp khi đó. Máy chủ kết nối bằng rclone đã như vậy, qua FUSE-T 1.2.9 lẫn macFUSE
5.5.0, và đĩa exFAT, FAT trên macOS 14.0 cũng thế. Chỉ nhìn loại ổ đĩa thì không biết sẽ ra sao, nên trên loại chưa được đo, Nối Dấu không đổi
dạng của tên nào và báo điều đó ngay trong cửa sổ. Để ghép tên ở đó, hãy đổi tên trên thiết bị chứa ổ đĩa, hoặc chuyển
tệp sang đĩa của máy Mac, ghép tên rồi đưa trở lại. Ổ đĩa coi hai dạng là hai tên khác nhau được xử lý giống hệt thư mục
chia sẻ NFS.

**Những tệp Phím tắt không chuyển được.** Ứng dụng Phím tắt không chuyển được một số tệp cho ứng dụng — trên macOS 27.3,
đó là tệp có tên đã ở dạng ghép, tệp nằm trong thư mục có tên ở dạng ghép và tệp trên NFS; trên 27.2, cả tệp trên exFAT
nữa. Khi đó thao tác sẽ báo là không nhận được tệp. Hãy chuyển đổi những tệp đó trong cửa sổ Chuyển đổi thủ công hoặc từ
menu Dịch vụ của Finder.

**Điều không được bảo đảm.** Có một trường hợp mà những cam kết ở trên không với tới. Khi bạn đang làm việc với tên trên ổ
đĩa như vậy, ứng dụng cũng báo điều này ngay trong cửa sổ, ở phần **Chi tiết**.

- **Ổ đĩa coi dạng ghép và dạng tách của một tên là hai tên khác nhau** — thường là thư mục chia sẻ NFS kết nối không có
  `nfc`. Ở đó không có `RENAME_EXCL` nên việc kiểm tra và đổi tên là hai lời gọi. Nếu đúng trong khoảnh khắc giữa hai lời
  gọi đó có chương trình khác hoặc máy tính khác tạo tệp mang chính tên ấy, tệp đó sẽ bị ghi đè. Không có sự hỗ trợ của ổ
  đĩa thì không thể lấp khe hở này. Điều này không xảy ra khi không có chương trình hay thiết bị nào khác đang tạo tệp
  trong thư mục đó
- **Dấu của tệp tải về, trên ổ đĩa như vậy.** Sau khi ghép tên ở đó thì không đặt dấu trở lại được, nên về sau khi mở
  ở nơi khác, tệp không được kiểm tra

## macOS và web

Ứng dụng đổi tên tệp ngay tại chỗ. Khi không thể hoặc không muốn cài ứng dụng, bạn có thể dùng bản web, sửa tên
theo cùng quy tắc ngay trong trình duyệt, tại [hobbyworker.me](https://hobbyworker.me/vi/services/jamomoa/).

| Kho mã nguồn | GitHub |
|---|---|
| **JamoMoaApple**<br><img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-0A84FF?logo=apple&logoColor=white"> <img alt="Universal: Apple Silicon + Intel" src="https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-5E5CE6"> <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white"> <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-yellow"> | [github.com/hobbyworker/JamoMoaApple](https://github.com/hobbyworker/JamoMoaApple) |
| **JamoMoaWeb**<br><img alt="Web Component" src="https://img.shields.io/badge/Web%20Component-custom%20element-29ABE2?logo=webcomponentsdotorg&logoColor=white"> <img alt="TypeScript 6" src="https://img.shields.io/badge/TypeScript-6-3178C6?logo=typescript&logoColor=white"> <img alt="Svelte 5" src="https://img.shields.io/badge/Svelte-5-FF3E00?logo=svelte&logoColor=white"> <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-yellow"> | [github.com/hobbyworker/JamoMoaWeb](https://github.com/hobbyworker/JamoMoaWeb) |

## Tải xuống

Tải tệp DMG từ [Releases](https://github.com/hobbyworker/JamoMoaApple/releases/latest), mở ra rồi kéo
**Nối Dấu** vào thư mục Ứng dụng. Ứng dụng tự kiểm tra bản cập nhật.

## Yêu cầu

- macOS 14.0 (Sonoma) trở lên, Apple Silicon và Intel
- Chạy trong App Sandbox — chỉ chạm tới những gì bạn thả vào hoặc chọn

## Dựng

```sh
make build       # ứng dụng
make test        # kiểm thử các lớp — không mở ứng dụng
make app-test    # các kiểm thử chỉ chạy được bên trong ứng dụng — ứng dụng mở lên một lúc
make check       # ranh giới giữa các lớp, tệp dự án, sandbox, danh mục chuỗi — sau khi dựng
```

Cài đặt ký và định danh không có trong kho. Trước lần dựng đầu tiên, hãy sao chép tệp mẫu và điền team ID Apple
Developer, tên cho bản dựng và bundle ID của riêng bạn. Thiếu tệp đó, việc dựng dừng lại ở
`Unable to open base configuration reference file ... Signing.xcconfig`.

```sh
cp Signing.xcconfig.example Signing.xcconfig
```

Địa chỉ trang web và dòng bản quyền là tùy chọn. Để trống thì bản dựng không có liên kết tới trang web và không có
dòng bản quyền. Không có hình biểu tượng thì ứng dụng dùng biểu tượng mặc định của hệ thống, còn thanh menu dùng một
ký hiệu của hệ thống.

Khi Xcode mở dự án, nó ghi lại tên sản phẩm trong các scheme dùng chung
(`JamoMoa.xcodeproj/xcshareddata/xcschemes/`) thành tên của bạn. Điều đó là bình thường và không cần commit.

## Cấu trúc

Các quy tắc nằm trong một gói Swift cục bộ, ở những mô-đun chỉ phụ thuộc hướng vào trong — lớp nào hướng ra ngoài sẽ
không biên dịch được.

```
Packages/JamoMoaKit/
├── Sources/Domain/          kế hoạch chuẩn hóa và việc thực hiện, quy tắc cho thư mục tự động và chuyển cài đặt, các use case mà view model gọi; mỗi việc chạm tới hệ thống có một protocol (chỉ dùng Foundation)
├── Sources/DataLayer/       các protocol đó trên macOS — hệ thống tệp POSIX (getattrlist · readdir · rename) · FSEvents · dấu trang có phạm vi bảo mật và quyền truy cập · cài đặt, tên của chúng và tệp cài đặt · thông tin tệp · sao chép · tạo tệp zip · bảng nhớ tạm · Finder · mục đăng nhập và Dock · phím tắt toàn cục
├── Sources/Presentation/    view model và các giá trị để vẽ, các thông tin của ứng dụng (AppInfo) — không có câu chữ, không có SwiftUI
└── Tests/                   kiểm thử Domain, DataLayer và Presentation (Swift Testing) — đĩa và hệ thống được thay bằng bản giả; DataLayer chạy trong thư mục tạm
JamoMoa/
├── App/                     khung ứng dụng, nơi lắp ráp (composition root), dịch vụ, Phím tắt, phím tắt toàn cục
├── Views/                   SwiftUI — cửa sổ danh sách, cửa sổ Thư mục tự động, cửa sổ Cài đặt, thanh menu, thông báo; Names.swift chuyển giá trị thành câu chữ; Settings/BrandComposition.swift là thứ một bản dựng khác thêm vào — thẻ cài đặt, các hàng trong menu và trong Cài đặt — ở đây không có
└── Resources/               danh mục chuỗi, tài nguyên hình, nguyên văn giấy phép nguồn mở
PackageTranslations/         chuỗi mà gói chưa có bản dịch — được chép vào bundle của gói trong ứng dụng đã build
JamoMoaTests/                những gì chỉ chạy được bên trong ứng dụng — ⌘Q trên menu thật
scripts/check_layers.py      các lớp — mỗi lớp được import và gọi gì (architecture-rules.json), chúng ở đâu (architecture.json), quy tắc không đúng ở chỗ nào và vì sao (architecture-exceptions.json)
scripts/check.py             những gì trình biên dịch không giữ được, gồm cả các lớp (make check)
```

`Package.swift` đặt ra các phụ thuộc — DataLayer → Domain ← Presentation. Target của ứng dụng liên kết tất cả, nhưng
chỉ `App/CompositionRoot.swift` import Domain hoặc DataLayer; các màn hình và những điểm vào khác (dịch vụ, Phím tắt)
chỉ thấy Presentation, còn view model gọi các use case của Domain, không bao giờ gọi protocol mà tầng dữ liệu cài đặt.
Các phụ thuộc — cả đồng hồ, ngôn ngữ của người dùng và thông tin của ứng dụng — được tạo và trao ở nơi lắp ráp. Những
ranh giới mà đồ thị mô-đun không vẽ được thì `scripts/check_layers.py` giữ; nó không dựng gì, chạy riêng được hoặc
chạy trong `make check`: các import (Domain chỉ import Foundation, Presentation chỉ import Domain, Foundation và
Observation, ứng dụng ngoài nơi lắp ráp chỉ import Presentation) và cả các lời gọi — Domain và Presentation không đọc
hay ghi tệp hoặc cài đặt, không viết câu chữ cho người dùng, không tự đọc đồng hồ hay ngôn ngữ của người dùng; các màn
hình không gọi dịch vụ hệ thống và không lưu cài đặt nào ngoài trạng thái hiển thị của mình. Chỗ nào quy tắc không
đúng thì `architecture-exceptions.json` nêu chỗ đó và lý do.

Tên tệp không bao giờ đi qua `URL` hay `FileManager` — cả hai đều tách đường dẫn thành NFD — nên tên được đọc bằng
`getattrlist` và `readdir`, vốn trả về đúng các byte trên đĩa, và được ghi bằng nhóm hàm `rename(2)`.

Tiêu chuẩn là không có cảnh báo nào dưới chế độ đồng thời nghiêm ngặt của Swift 6; gói và các target của ứng dụng coi
cảnh báo là lỗi khi dựng. Cảnh báo được sửa, không bị tắt đi.

## Dùng

- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) — phím tắt toàn cục
