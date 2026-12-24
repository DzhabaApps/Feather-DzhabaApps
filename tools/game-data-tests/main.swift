import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

let share = URL(string: "https://disk.yandex.ru/d/example")!
let host = URL(string: "https://mds.storage.yandex.net/file")!
precondition(GameDataSource.accepts(share))
precondition(!GameDataSource.accepts(URL(string: "https://disk.yandex.ru.other.test/d/example")!))
precondition(!GameDataSource.accepts(URL(string: "https://disk.yandex.ru/d/example/nested")!))
precondition(GameDataSource.acceptsDownload(host))
precondition(!GameDataSource.acceptsDownload(URL(string: "https://other.test/?url=storage.yandex.net")!))
precondition(GameDataSource.safeName("GTAV"))
precondition(GameDataSource.safeName("GTAV.zip"))
precondition(GameDataSource.progressText(received: 215_000_000, total: 21_055_817_375) == "215 МБ из 21,06 ГБ")
precondition(GameDataSource.progressText(received: 3_420_000_000, total: 21_055_817_375) == "3,42 ГБ из 21,06 ГБ")
precondition(GameDataSource.byteCount(21_055_817_375) == "21,06 ГБ")
precondition(GameDataSource.progressText(received: 23_000_000, total: -1) == "23 МБ")
precondition(!GameDataSource.safeName("../GTAV"))
precondition(!GameDataSource.safeName("folder\\GTAV"))

let block = GameDataSource.blockSize
let size: Int64 = 21_066_305_489
precondition(GameDataSource.range(from: 0, size: size) == 0...(block - 1))
precondition(GameDataSource.range(from: block, size: size) == block...(2 * block - 1))
precondition(GameDataSource.range(from: size - 4, size: size) == (size - 4)...(size - 1))
precondition(GameDataSource.range(from: size, size: size) == nil)

func response(_ status: Int, _ contentRange: String, _ tag: String) -> HTTPURLResponse {
    HTTPURLResponse(url: host, statusCode: status, httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Range": contentRange, "ETag": tag])!
}

let etag = "\"archive-v1\""
let last = (size - 4)...(size - 1)
let header = "bytes \(last.lowerBound)-\(last.upperBound)/\(size)"
let accepted = try GameDataSource.checkedETag(response(206, header, etag), range: last, size: size, previous: etag)
precondition(accepted == etag)
let yandexTag = "5f6118941202525a4e6c14e13069b26e"
let yandexAccepted = try GameDataSource.checkedETag(response(206, header, yandexTag), range: last, size: size, previous: "\"" + yandexTag + "\"")
precondition(yandexAccepted == yandexTag)
for invalid in [response(200, header, etag), response(206, "bytes 0-3/4", etag),
                response(206, header, "\"archive-v2\""), response(206, header, "W/" + etag),
                response(412, header, etag)] {
    precondition((try? GameDataSource.checkedETag(invalid, range: last, size: size, previous: etag)) == nil)
}
print("Game data: share recognition, safe filename, 64-bit checkpoints, exact range and unchanged file identity passed.")

let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
let s3 = "https://s3.ru1.storage.beget.cloud/49dc4dd82f2c-drstorefiles/public/catalog/v1/app/"
let archive = URL(string: s3 + digest + ".zip")!
precondition(GameDataSource.direct(archive))
precondition(GameDataSource.digest(archive) == digest)
precondition(!GameDataSource.direct(URL(string: s3 + digest + ".ipa")!))
precondition(!GameDataSource.direct(URL(string: s3.replacingOccurrences(of: "public", with: "private") + "a.zip")!))
precondition(!GameDataSource.direct(URL(string: "https://files.dzhabaapps.ru.fake.test/other/a.zip")!))
precondition(!GameDataSource.direct(URL(string: "https://files.dzhabaapps.ru/other/a.zip?token=bad")!))
let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: fixture) }
try Data("abc".utf8).write(to: fixture)
try GameDataSource.verify(fixture, expected: digest)
try Data("abd".utf8).write(to: fixture)
precondition((try? GameDataSource.verify(fixture, expected: digest)) == nil)
var rate = TransferRate()
precondition(rate.update(0, total: size, now: 0) == "")
precondition(rate.update(1, total: size, now: 0.1) == nil)
precondition(rate.update(5_000_000, total: 15_000_000, now: 1) == "5 МБ/с · осталось ≈ 2 с")
precondition(rate.update(100, total: size, now: 2) == "")
precondition(rate.update(200, total: size, now: 90) == "")
print("Managed file URL, SHA-256, rate, ETA and pause recovery checks passed.")
rate.foreground(now: 91)
precondition(rate.update(1_000_000_000, total: size, now: 91.1) == "")
precondition(rate.update(2_000_000_000, total: size, now: 92.4) == "")
precondition(rate.update(2_100_000_000, total: size, now: 93) == "")
precondition(rate.update(2_105_000_000, total: 2_115_000_000, now: 94) == "5 МБ/с · осталось ≈ 2 с")
