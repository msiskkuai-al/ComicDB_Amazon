# =============================================================
# 2번: Amazon Books 국가별 베스트셀러 — 목요일 순위 수집 → 책 상세정보 수집 (구글 드라이브판)
#
#  기준일 = 한국시간 목요일. 매주 목요일에 1번(교보문고) 다음으로 이 파일을 실행합니다.
#   1단계: 23개 시장의 순위표(시장마다 1~50위, 51~100위 두 페이지)를 받습니다.
#          - 막힌 시장은 기다리지 않고 다음 시장으로. 받은 페이지는 받는 즉시 순위와 확보 시각을 RDS에 저장
#          - 첫 순회 뒤 빠진 시장·페이지만 최대 두 번 더 시도 (페이지마다 최대 3번, 다시 하기 전 COOLDOWN_MIN분 쉼)
#          - 그래도 빠진 페이지가 있으면 책 정보는 시작하지 않고, 빠진 시장과 HTML로 저장할 주소를 알려 줍니다
#            → 담당자: 그 주소를 목요일 안에 열어 HTML로 저장 → 드라이브 amazon/check_missing_HTML/ 에 넣기
#                      → 3번 실행 → 이 2번을 다시 실행
#          - 모든 순위가 모이면 이 주의 기준 순위로 고정. 그 뒤로는 순위를 다시 받거나 바꾸지 않습니다
#   2단계: 순위표에 오른 책의 상세 정보를 수집 (금~월요일에 이어서 받아도 됨)
#          - 막힌 나라는 기다리지 않고 다음 나라로, 한 바퀴 뒤 80분 쉬고 막혔던 나라만 한 번 더
#  저장 (구글 드라이브 Comic_DB):
#   - 진행 상태: amazon/amazon_rds/amz_lists_YYYYMMDD.rds, amz_details_YYYYMMDD.rds
#                (그 주 목요일 이름으로 고정해 계속 덧붙여 갱신)
#   - 다 받으면: amazon/amazon_rawdata/amazon_top100_YYMMDD.xlsx (그 주 원자료)
#                amazon/amazon_rawdata/amazon_top100_panel.xlsx (모든 주차를 쌓은 누적 패널)
#  - 실시간 순위는 기준일(목요일) 당일에만 받습니다. 금요일 순위로 목요일 자료를 채우지 않습니다.
#  - 드라이브 저장에 실패하면 '완료'로 표시하지 않고, 내 컴퓨터 사본(LOCAL_DIR)과 오류 기록을 남깁니다.
#  - 처음 실행할 때 한 번, 크롬에서 구글 로그인(GOOGLE_EMAIL 계정)을 묻습니다. 허용 화면에서 'Google Drive' 항목을 체크하세요.
#  - 아마존 약관은 자동 수집을 제한합니다. 연구·개인 용도로만 쓰시고, 요청 간격은 줄이지 마세요.
# =============================================================

# 1. 패키지 ----------------------------------------------------
pkgs <- c("httr", "rvest", "xml2", "stringr", "dplyr", "writexl", "readxl", "jsonlite", "chromote", "googledrive", "httpuv")
new  <- pkgs[!pkgs %in% rownames(installed.packages())]
if (length(new)) install.packages(new)
suppressPackageStartupMessages({
  library(httr); library(rvest); library(stringr); library(dplyr)
})

# 2. 수집 대상 (나라별 베스트셀러 주소) ------------------------
#  - en: TRUE면 상품 페이지를 영어 화면(/-/en/)으로 요청 → 항목명이 영어로 통일됨
#        (영어를 지원하지 않는 사이트면 자동으로 현지어 페이지로 다시 받습니다)
#  - currency: 가격 표시 통화 (현지 통화로 고정)
TARGETS <- tibble::tribble(
  ~platform,      ~country,        ~code, ~currency, ~en,   ~list_url,
  "amazon books", "us",            "US",  "USD",     FALSE, "https://www.amazon.com/gp/bestsellers/books/4366",
  "amazon books", "캐나다",        "CA",  "CAD",     FALSE, "https://www.amazon.ca/gp/bestsellers/books/13932641",
  "amazon books", "멕시코",        "MX",  "MXN",     FALSE, "https://www.amazon.com.mx/gp/bestsellers/books/9570133011/ref=zg_bs_nav_books_1",
  "amazon books", "브라질",        "BR",  "BRL",     FALSE, "https://www.amazon.com.br/gp/bestsellers/books/7842710011",
  "amazon books", "영국",          "GB",  "GBP",     FALSE, "https://www.amazon.co.uk/gp/bestsellers/books/274081",
  "amazon books", "아일랜드",      "IE",  "EUR",     FALSE, "https://www.amazon.ie/gp/bestsellers/books/94786409031",
  "amazon books", "독일",          "DE",  "EUR",     TRUE,  "https://www.amazon.de/gp/bestsellers/books/287621",
  "amazon books", "프랑스",        "FR",  "EUR",     TRUE,  "https://www.amazon.fr/gp/bestsellers/books/301133",
  "amazon books", "이탈리아",      "IT",  "EUR",     TRUE,  "https://www.amazon.it/gp/bestsellers/books/508784031",
  "amazon books", "스페인",        "ES",  "EUR",     TRUE,  "https://www.amazon.es/gp/bestsellers/books/902516031",
  "amazon books", "네덜란드",      "NL",  "EUR",     TRUE,  "https://www.amazon.nl/gp/bestsellers/books/16437522031",
  "amazon books", "벨기에",        "BE",  "EUR",     TRUE,  "https://www.amazon.com.be/-/en/gp/bestsellers/books/27882919031/ref=zg_bs_nav_books_1",
  "amazon books", "스웨덴",        "SE",  "SEK",     TRUE,  "https://www.amazon.se/gp/bestsellers/books/20686376031",
  "amazon books", "폴란드",        "PL",  "PLN",     TRUE,  "https://www.amazon.pl/gp/bestsellers/books/20788874031/ref=zg_bs_nav_books_1",
  "amazon books", "일본",          "JP",  "JPY",     TRUE,  "https://www.amazon.co.jp/-/en/gp/bestsellers/books/2501045051/ref=zg_bs_unv_books_2_2278488051_2",
  "amazon books", "인도",          "IN",  "INR",     FALSE, "https://www.amazon.in/gp/bestsellers/books/1318104031",
  "amazon books", "싱가포르",      "SG",  "SGD",     FALSE, "https://www.amazon.sg/gp/bestsellers/books/6401273051/ref=zg_bs_nav_books_1",
  "amazon books", "호주",          "AU",  "AUD",     FALSE, "https://www.amazon.com.au/gp/bestsellers/books/4893847051/ref=zg_bs_nav_books_1",
  "amazon books", "아랍에미리트",  "AE",  "AED",     TRUE,  "https://www.amazon.ae/gp/bestsellers/books/12379685031/ref=zg_bs_nav_books_1",
  "amazon books", "사우디아라비아","SA",  "SAR",     TRUE,  "https://www.amazon.sa/-/en/gp/bestsellers/books/16964837031/ref=zg_bs_nav_books_1",
  "amazon books", "튀르키예",      "TR",  "TRY",     FALSE, "https://www.amazon.com.tr/gp/bestsellers/books/13808228031/ref=zg_bs_nav_books_1",
  "amazon books", "이집트",        "EG",  "EGP",     TRUE,  "https://www.amazon.eg/-/en/gp/bestsellers/books/21826601031/ref=zg_bs_nav_books_1",
  "amazon books", "남아프리카공화국","ZA", "ZAR",     FALSE, "https://www.amazon.co.za/gp/bestsellers/books/28015965031/ref=zg_bs_nav_books_1"
)

# 3. 실행 설정 -------------------------------------------------
# ★ 구글 드라이브 (1·2·3번 코드 모두 같게)
DRIVE_FOLDER_ID  <- "1RxL4VohlpPH1H0zlUNqZpVZdvC4i0XoZ"   # 내 드라이브 / Comic_DB 폴더 (폴더 주소 끝의 ID)
GOOGLE_EMAIL     <- "msiskku.ai@gmail.com"   # Comic_DB 소유 계정. 이 계정으로 로그인합니다 (다른 계정을 쓰려면 여기만 바꾸기)
DRIVE_LOCAL_PATH <- NULL   # 보통 NULL. 구글 드라이브 데스크톱 앱 폴더로 쓰려면 그 안의 Comic_DB 경로. 예) "G:/내 드라이브/Comic_DB"
# 내 컴퓨터 사본·오류 기록을 두는 곳  (윈도우: C:/Users/사용자/Comic_DB_local)
LOCAL_DIR        <- file.path(if (nzchar(Sys.getenv("USERPROFILE"))) Sys.getenv("USERPROFILE") else path.expand("~"), "Comic_DB_local")

# ★ 기준일 = 한국시간 목요일
#   "auto" (기본): 목요일에 실행하면 그날이 기준일 → 새 주차를 순위표부터 받습니다.
#     - 금~월요일에 실행하면 지난 목요일 주차를 이어서 받습니다 (순위는 다시 받지 않고 책 정보만)
#     - 목요일로부터 NEW_WAVE_DAYS일이 지난 화·수요일에는 자동으로 이어받지 않습니다 (다음 목요일에 새 주차)
#   날짜를 직접 쓰면 그 목요일 주차를 이어받음: 예) BASE_DATE <- "2026-12-10"  (5일이 지난 주차를 마저 받을 때)
#   ※ 다 받은 뒤에는 "auto"로 되돌려 두세요.
BASE_DATE     <- "auto"
NEW_WAVE_DAYS <- 5

# 책 정보를 받을 나라. 전체: NULL / 일부만: c("일본", "싱가포르")
# (순위표는 이 설정과 상관없이 23개 시장을 모두 받습니다)
COUNTRIES <- NULL

TOP_N      <- 100         # 나라별 몇 위까지 책 정보를 받을지 (1~100)
DETAILS    <- TRUE        # FALSE면 순위표(1단계)만 수집
USE_CHROME <- FALSE       # 일반 요청이 계속 막히면 TRUE (PC의 크롬으로 페이지를 엽니다)
TEST_MODE  <- FALSE       # TRUE면 시험: 3개국 x 상위 5개만, 요일 상관없이 받고 드라이브에는 올리지 않음 (LOCAL_DIR에 TEST 이름으로)

# 차단 방지 속도 조절 -------------------------------------------
DELAY       <- c(6, 12)   # 요청 사이 대기(초, 이 범위에서 무작위)
BREAK_EVERY <- 40         # 이만큼 요청할 때마다
BREAK_SEC   <- c(180, 300)#   길게 쉬기(초)
COOLDOWN_MIN <- 80        # 막혔던 시장·나라를 다시 시도하기 전에 쉬는 시간(분)
RANK_TRIES   <- 3         # 순위표 페이지마다 한 번 실행에서 시도할 최대 횟수 (첫 순회 포함 → 재시도 최대 2번)
DRIVE_SYNC_EVERY <- 25    # 책 정보를 이만큼 받을 때마다 드라이브에 저장 (내 컴퓨터 사본은 한 권마다 저장)

# =============================================================
# [공통] 구글 드라이브 · 기준일(목요일) · 누적 패널
#   1·2·3번 코드에 똑같은 내용이 들어 있습니다. 고칠 때는 세 파일을 함께 고치세요.
# =============================================================
`%||%` <- function(a, b) if (is.null(a)) b else a
KST <- "Asia/Seoul"
kst_today <- function() as.Date(format(Sys.time(), "%Y-%m-%d", tz = KST))
kst_now   <- function() format(Sys.time(), "%Y-%m-%d %H:%M:%S", tz = KST)
wday_num  <- function(d) as.POSIXlt(d)$wday                       # 0 = 일요일 … 4 = 목요일
wday_ko   <- function(d) c("일", "월", "화", "수", "목", "금", "토")[wday_num(d) + 1]
yymmdd    <- function(d) format(d, "%y%m%d")
kst_date_of <- function(t) as.Date(format(t, "%Y-%m-%d", tz = KST))

# 드라이브 안의 폴더 (Comic_DB 아래)
REL <- list(kyobo_rds = "kyobo/kyobo_rds", kyobo_raw = "kyobo/kyobo_rawdata",
            amazon_rds = "amazon/amazon_rds", amazon_raw = "amazon/amazon_rawdata",
            amazon_html = "amazon/check_missing_HTML")

# ---- 기준일(대상 목요일, 한국시간) ----------------------------------------------
#  "auto": 오늘이 목요일이면 오늘. 금~월(목요일 뒤 5일 미만)이면 지난 목요일 자료를 이어받음.
#          화·수(5일 이상 지남)는 자동으로 이어받지 않음 → 새 주차는 다음 목요일에 시작.
#  날짜 지정(예: "2026-12-10"): 그 목요일의 RDS를 읽어 이어받음 (5일이 지난 주차를 마저 받을 때).
resolve_base_date <- function(base_date = "auto", new_wave_days = 5) {
  today <- kst_today()
  if (!is.null(base_date) && !identical(base_date, "auto")) {
    d <- tryCatch(as.Date(base_date), error = function(e) as.Date(NA))
    if (is.na(d)) stop("BASE_DATE 형식이 잘못되었습니다 (예: \"2026-12-10\"): ", base_date, call. = FALSE)
    if (wday_num(d) != 4) stop("BASE_DATE는 목요일이어야 합니다: ", format(d), call. = FALSE)
    if (d > today) stop("BASE_DATE가 오늘(한국시간)보다 뒤입니다: ", format(d), call. = FALSE)
    return(list(date = d, auto = FALSE, expired = FALSE))
  }
  if (wday_num(today) == 4) return(list(date = today, auto = TRUE, expired = FALSE))
  thu <- today - ((wday_num(today) - 4) %% 7)
  list(date = thu, auto = TRUE, expired = as.numeric(today - thu) >= new_wave_days)
}
# 실시간 순위는 기준일(목요일) 당일에만 수집 — 금요일 순위로 목요일 자료를 채우지 않음
live_ok <- function(base) identical(kst_today(), base)
# 목요일인데 BASE_DATE가 지난 주차로 지정되어 있으면 확인 (오늘 새 순위를 먼저 받아야 하므로)
check_old_base <- function(bd) {
  if (bd$auto || wday_num(kst_today()) != 4 || bd$date >= kst_today()) return(invisible(TRUE))
  cat(sprintf("※ 오늘은 목요일인데 BASE_DATE가 지난 주차(%s)로 지정되어 있습니다.\n   오늘 새 순위를 받으려면 BASE_DATE <- \"auto\" 로 바꿔 실행하세요.\n",
              format(bd$date)))
  if (interactive() && !tolower(trimws(readline("   그래도 지난 주차를 이어서 받으려면 y 입력 후 Enter: "))) %in% c("y", "yes", "ㅛ"))
    stop("중단했습니다. BASE_DATE <- \"auto\" 로 바꿔 다시 실행하세요.", call. = FALSE)
  invisible(TRUE)
}

# ---- 구글 드라이브 읽기·쓰기 ------------------------------------------------------
#  드라이브가 원본, 내 컴퓨터 LOCAL_DIR 에는 사본을 둡니다.
#  드라이브 저장에 실패하면 사본과 오류 기록을 남기고, 같은 컴퓨터에서 다시 실행할 때 먼저 올립니다.
DRV <- new.env()
DRV$failed <- character(); DRV$conflict <- character(); DRV$folders <- list(); DRV$off <- FALSE

# 구글 로그인 + Comic_DB 폴더 확인
#  - GOOGLE_EMAIL 계정으로 로그인합니다. 저장된 로그인이 있으면 창 없이 바로 넘어가고,
#    없으면 크롬에 그 계정이 미리 골라진 로그인 창이 열립니다 (처음 한 번).
#  - 다른 계정으로 로그인됐거나, 허용 화면에서 구글 드라이브 항목을 체크하지 않아 권한이 없으면
#    저장된 로그인을 버리고 브라우저에서 한 번 더 로그인합니다.
#  - 그래도 안 되면 로그인한 계정과 실제 오류를 보여 주고 멈춥니다.
drive_connect <- function(off = FALSE) {
  dir.create(LOCAL_DIR, recursive = TRUE, showWarnings = FALSE)
  DRV$off <- isTRUE(off)
  if (DRV$off) { cat("시험 모드: 구글 드라이브에 올리지 않고 내 컴퓨터에만 저장합니다 →", LOCAL_DIR, "\n"); return(invisible(TRUE)) }
  if (!is.null(DRIVE_LOCAL_PATH)) {
    if (!dir.exists(DRIVE_LOCAL_PATH)) stop("DRIVE_LOCAL_PATH 폴더가 없습니다: ", DRIVE_LOCAL_PATH, call. = FALSE)
    cat("구글 드라이브(동기화 폴더):", DRIVE_LOCAL_PATH, "\n")
    return(invisible(TRUE))
  }
  options(googledrive_quiet = TRUE)
  want <- if (is.null(GOOGLE_EMAIL) || !nzchar(trimws(GOOGLE_EMAIL))) NULL else tolower(trimws(GOOGLE_EMAIL))
  acct <- want %||% "Comic_DB 권한이 있는 계정"
  guide <- sprintf(paste0("   크롬에 구글 로그인 창이 열리면: %s 선택 → 허용 화면에서 'Google Drive' 항목 체크 → 계속\n",
                          "   → 'Authentication complete'가 뜨면 창을 닫으세요. 창이 사라졌거나 멈춰 있으면 R에서 Esc 후 다시 실행.\n"), acct)
  if (!googledrive::drive_has_token())
    cat(sprintf("구글 로그인 확인 중… (크롬에 로그인 창이 열리면 %s 선택 → 'Google Drive' 항목 체크 → 계속)\n", acct))
  problem <- NULL; who <- NA_character_; msg <- ""
  for (k in 1:2) {
    if (k == 2) {                                         # 한 번 더: 저장된 로그인을 쓰지 않고 브라우저에서 새로
      cat("\n※ ", problem, "\n   → 브라우저에서 다시 로그인합니다.\n", guide, sep = "")
      googledrive::drive_auth(email = NA)
    } else if (is.null(want)) googledrive::drive_auth() else googledrive::drive_auth(email = want)
    who <- tryCatch(tolower(gargle::token_email(googledrive::drive_token())), error = function(e) NA_character_)
    if (!is.null(want) && !is.na(who) && who != want) {
      problem <- sprintf("다른 계정(%s)으로 로그인되었습니다. 이 코드는 %s 계정으로 Comic_DB에 들어갑니다.", who, want)
      next
    }
    base <- tryCatch(googledrive::drive_get(googledrive::as_id(DRIVE_FOLDER_ID)), error = function(e) e)
    if (!inherits(base, "error") && nrow(base)) {
      cat(sprintf("구글 드라이브 연결: %s → %s\n", if (is.na(who)) "(계정 확인 못 함)" else who, base$name[1]))
      if (link_edit_shared(base))
        cat("※ 참고: Comic_DB 폴더가 '링크가 있는 모든 사용자(편집자)'로 공유되어 있습니다.",
            "이 코드는 위 계정으로 들어가므로, 자료 보호를 위해 공유를 '제한됨'으로 돌려도 됩니다.\n")
      return(invisible(TRUE))
    }
    msg <- if (inherits(base, "error")) conditionMessage(base) else "폴더 정보가 비어 있음"
    if (grepl("insufficient", msg, ignore.case = TRUE) && grepl("scope", msg, ignore.case = TRUE)) {
      problem <- "로그인할 때 구글 드라이브 권한이 허용되지 않았습니다 (허용 화면의 'Google Drive' 항목이 체크되지 않음)."
      next
    }
    problem <- NULL
    break
  }
  if (!is.null(problem))
    stop(problem, "\n  크롬에서 ", acct, " 으로 로그인되어 있는지 확인하고, 허용 화면에서 'Google Drive' 항목을 체크한 뒤 다시 실행하세요.",
         call. = FALSE)
  why <- if (grepl("404|not ?found", msg, ignore.case = TRUE)) "이 계정에서 Comic_DB 폴더를 찾을 수 없습니다 (폴더 ID가 바뀌었거나, 이 계정에 공유되지 않은 폴더)"
         else if (grepl("403|forbidden|permission", msg, ignore.case = TRUE)) "이 계정에 Comic_DB 폴더 권한이 없습니다"
         else "구글 드라이브에 연결하지 못했습니다 (인터넷 연결을 확인하세요)"
  stop(sprintf("%s\n  로그인한 계정: %s\n  폴더 ID(DRIVE_FOLDER_ID): %s\n  원래 오류: %s", why,
               if (is.na(who)) "확인 못 함" else who, DRIVE_FOLDER_ID, msg), call. = FALSE)
}

# 폴더가 '링크가 있는 모든 사용자'에게 편집 권한으로 공유되어 있는지 (공유 정보를 못 읽으면 FALSE)
link_edit_shared <- function(base) {
  perms <- tryCatch(base$drive_resource[[1]]$permissions, error = function(e) NULL)
  any(vapply(perms %||% list(), function(p)
    identical(p$type, "anyone") && isTRUE(p$role %in% c("writer", "fileOrganizer", "organizer")), logical(1)))
}

# 오류나 Esc로 멈출 때 RStudio 디버거(Browse[1]>)가 열리지 않게, 안내만 보여 주고 끝냄
run_safely <- function(expr) {
  tryCatch(expr,
           interrupt = function(e) cat("\n멈췄습니다 (Esc). 다시 실행하면 저장된 데서 이어서 합니다.\n"),
           error = function(e) {
             cat("\n※ 멈췄습니다:", conditionMessage(e), "\n")
             invisible(NULL)
           })
}

drive_folder_id <- function(rel) {
  if (!is.null(DRV$folders[[rel]])) return(DRV$folders[[rel]])
  id <- DRIVE_FOLDER_ID
  for (part in strsplit(rel, "/", fixed = TRUE)[[1]]) {
    kids <- googledrive::drive_ls(googledrive::as_id(id), type = "folder")
    hit <- kids[kids$name == part, ]
    if (!nrow(hit)) {
      cat("구글 드라이브에 폴더를 만듭니다:", part, "\n")
      hit <- googledrive::drive_mkdir(part, path = googledrive::as_id(id))
    }
    id <- hit$id[1]
  }
  DRV$folders[[rel]] <- id
  id
}

parse_drive_time <- function(x) as.POSIXct(strptime(x, "%Y-%m-%dT%H:%M:%OS", tz = "UTC"))
EMPTY_LS <- data.frame(name = character(), id = character(), modified = as.POSIXct(character()),
                       md5 = character(), folder = logical(), stringsAsFactors = FALSE)

# 드라이브 폴더의 파일 목록: name, id, modified(수정 시각), md5, folder
remote_ls <- function(rel) {
  if (!is.null(DRIVE_LOCAL_PATH)) {
    d <- file.path(DRIVE_LOCAL_PATH, rel)
    if (!dir.exists(d)) return(EMPTY_LS)
    f <- list.files(d, full.names = TRUE, all.files = FALSE)
    if (!length(f)) return(EMPTY_LS)
    isdir <- dir.exists(f)
    md5 <- rep(NA_character_, length(f)); md5[!isdir] <- unname(tools::md5sum(f[!isdir]))
    return(data.frame(name = basename(f), id = f, modified = file.mtime(f), md5 = md5, folder = isdir,
                      stringsAsFactors = FALSE))
  }
  fid <- drive_folder_id(rel)
  x <- googledrive::drive_ls(googledrive::as_id(fid))
  if (!nrow(x)) return(EMPTY_LS)
  res <- x$drive_resource
  data.frame(name = x$name, id = x$id,
             modified = parse_drive_time(vapply(res, function(r) r$modifiedTime %||% NA_character_, "")),
             md5 = vapply(res, function(r) r$md5Checksum %||% NA_character_, ""),
             folder = vapply(res, function(r) identical(r$mimeType, "application/vnd.google-apps.folder"), logical(1)),
             stringsAsFactors = FALSE)
}

remote_download <- function(id, dest) {
  dir.create(dirname(dest), recursive = TRUE, showWarnings = FALSE)
  if (!is.null(DRIVE_LOCAL_PATH)) { if (!file.copy(id, dest, overwrite = TRUE)) stop("동기화 폴더에서 복사하지 못했습니다: ", id); return(invisible(TRUE)) }
  googledrive::drive_download(googledrive::as_id(id), path = dest, overwrite = TRUE)
  invisible(TRUE)
}

remote_upload <- function(src, rel, name, id = NULL) {
  if (!is.null(DRIVE_LOCAL_PATH)) {
    d <- file.path(DRIVE_LOCAL_PATH, rel); dir.create(d, recursive = TRUE, showWarnings = FALSE)
    dest <- file.path(d, name); tmp <- paste0(dest, ".uploading")
    if (!(file.copy(src, tmp, overwrite = TRUE) && file.rename(tmp, dest))) { unlink(tmp); stop("동기화 폴더에 쓰지 못했습니다: ", dest) }
    return(list(id = dest, md5 = unname(tools::md5sum(dest))))
  }
  f <- if (!is.null(id)) googledrive::drive_update(googledrive::as_id(id), media = src) else {
    fid <- drive_folder_id(rel)
    googledrive::drive_upload(src, path = googledrive::as_id(fid), name = name)
  }
  g <- googledrive::drive_get(googledrive::as_id(f$id[1]))            # 올라간 파일 다시 확인
  list(id = g$id[1], md5 = g$drive_resource[[1]]$md5Checksum %||% NA_character_)
}

local_file <- function(rel, name) file.path(LOCAL_DIR, rel, name)
sync_path  <- function(rel, name) file.path(LOCAL_DIR, rel, ".sync", paste0(name, ".rds"))
read_sync  <- function(rel, name) { p <- sync_path(rel, name); if (file.exists(p)) tryCatch(readRDS(p), error = function(e) list()) else list() }
write_sync <- function(rel, name, st) { p <- sync_path(rel, name); dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE); saveRDS(st, p) }
md5_of     <- function(p) unname(tools::md5sum(p))
is_pending <- function(rel, name) isTRUE(read_sync(rel, name)$pending)   # 드라이브에 못 올린 사본이 있는지

remote_find <- function(rel, name) {
  x <- remote_ls(rel); x <- x[x$name == name & !x$folder, , drop = FALSE]
  if (nrow(x) > 1) {
    cat(sprintf("※ 드라이브 %s 에 같은 이름 파일이 %d개 있습니다 → 가장 최근 것을 씁니다: %s\n", rel, nrow(x), name))
    x <- x[order(x$modified, decreasing = TRUE), , drop = FALSE]
  }
  if (nrow(x)) x[1, , drop = FALSE] else NULL
}

# 드라이브의 최신 파일을 내 컴퓨터 사본으로 받아 그 경로를 돌려줌 (드라이브에 없으면 NULL)
pull <- function(rel, name) {
  lp <- local_file(rel, name)
  if (DRV$off) return(if (file.exists(lp)) lp else NULL)
  st <- read_sync(rel, name)
  remote <- remote_find(rel, name)
  if (isTRUE(st$pending) && file.exists(lp)) {           # 지난번에 드라이브에 못 올린 사본
    if (is.null(remote) || remote$md5 %in% c(st$remote_md5, st$tried)) {
      cat("지난번에 구글 드라이브에 못 올린 사본이 있어 먼저 올립니다:", name, "\n")
      push(rel, name)
      return(lp)
    }
    bk <- sub("(\\.[A-Za-z0-9]+)$", paste0("_local_", format(Sys.time(), "%Y%m%d_%H%M%S"), "\\1"), lp)
    file.rename(lp, bk); write_sync(rel, name, list())
    cat(sprintf("※ 드라이브의 %s 가 다른 곳에서 더 새로 저장되어 그것을 씁니다. 못 올렸던 내 사본은 %s 로 남겨 둡니다.\n", name, bk))
  }
  if (is.null(remote)) return(NULL)
  if (!(file.exists(lp) && identical(md5_of(lp), remote$md5))) remote_download(remote$id, lp)
  write_sync(rel, name, list(id = remote$id, remote_md5 = remote$md5, pending = FALSE))
  lp
}

# 내 컴퓨터 사본을 드라이브에 저장(같은 이름이면 덮어써서 갱신). 성공하면 TRUE
#  guard = TRUE (진행 상태 RDS): 이번 실행 중에 드라이브 파일이 다른 곳(다른 PC, 3번 코드)에서 바뀌었으면 덮어쓰지 않음
push <- function(rel, name, guard = FALSE) {
  lp <- local_file(rel, name)
  if (DRV$off) return(TRUE)
  st <- read_sync(rel, name)
  tried <- FALSE; mine <- NA_character_
  res <- tryCatch({
    if (!file.exists(lp)) stop("내 컴퓨터 사본이 없습니다: ", lp)
    mine <- md5_of(lp)
    remote <- remote_find(rel, name)
    if (guard && !is.null(remote) && !(remote$md5 %in% c(st$remote_md5, st$tried, mine))) {
      DRV$conflict <- unique(c(DRV$conflict, file.path(rel, name)))
      stop("실행하는 동안 드라이브의 이 파일이 다른 곳(다른 PC나 3번 코드)에서 바뀌어 덮어쓰지 않았습니다")
    }
    if (!is.null(remote) && identical(remote$md5, mine)) {
      list(id = remote$id, md5 = mine)                     # 드라이브에 이미 같은 내용이 있음
    } else {
      tried <- TRUE
      up <- remote_upload(lp, rel, name, if (!is.null(remote)) remote$id else NULL)
      if (is.na(up$md5) || !identical(up$md5, mine)) stop("드라이브에 올라간 파일이 내 사본과 다릅니다(확인 실패)")
      up
    }
  }, error = function(e) e)
  if (inherits(res, "error")) {
    msg <- conditionMessage(res)
    st$pending <- TRUE; st$error <- msg; st$failed_at <- kst_now()
    if (tried && !is.na(mine)) st$tried <- utils::tail(unique(c(st$tried, mine)), 20)
    write_sync(rel, name, st)
    first <- !(file.path(rel, name) %in% DRV$failed)          # 같은 파일은 처음 실패할 때만 자세히 표시
    DRV$failed <- unique(c(DRV$failed, file.path(rel, name)))
    cat(sprintf("[%s] %s/%s 저장 실패: %s\n", kst_now(), rel, name, msg),
        file = file.path(LOCAL_DIR, "drive_errors.log"), append = TRUE)
    if (first) cat(sprintf("※ 구글 드라이브 저장 실패: %s/%s\n   오류: %s\n   내 컴퓨터 사본(복구용): %s\n   (계속 진행하면서 다음 저장 때 다시 올려 봅니다)\n",
                           rel, name, msg, lp))
    return(FALSE)
  }
  write_sync(rel, name, list(id = res$id, remote_md5 = res$md5, pending = FALSE))
  DRV$failed <- setdiff(DRV$failed, file.path(rel, name))
  TRUE
}

# 지난 실행에서 드라이브에 못 올린 사본이 있으면 먼저 올림 (그사이 드라이브 쪽이 바뀌었으면 드라이브 것을 씀)
flush_pending <- function(rels) {
  if (DRV$off) return(invisible(TRUE))
  for (rel in rels) for (f in list.files(file.path(LOCAL_DIR, rel, ".sync"), pattern = "\\.rds$")) {
    name <- sub("\\.rds$", "", f)
    if (is_pending(rel, name) && file.exists(local_file(rel, name))) tryCatch(pull(rel, name), error = function(e) NULL)
  }
  invisible(TRUE)
}

# 실행 끝에 드라이브 저장 실패가 남아 있으면 알리고 FALSE (→ '완료'로 표시하지 않음)
drive_report <- function() {
  if (!length(DRV$failed)) return(TRUE)
  cat(sprintf("\n※※ 구글 드라이브 저장 실패 %d건 → 이번 실행은 '완료'로 표시하지 않습니다.\n", length(DRV$failed)))
  for (f in DRV$failed) cat("   -", f, "  (내 컴퓨터 사본:", file.path(LOCAL_DIR, f), ")\n")
  if (length(DRV$conflict))
    cat("   다른 곳에서 바뀐 파일은 덮어쓰지 않았습니다. 이 코드를 다시 실행하면 드라이브의 최신 파일을 받아 이어서 하고,\n",
        "  이번 실행의 내 사본은 이름 끝에 _local_날짜 를 붙여 LOCAL_DIR에 남겨 둡니다.\n")
  if (length(setdiff(DRV$failed, DRV$conflict)))
    cat("   인터넷·로그인 상태를 확인하고 같은 컴퓨터에서 이 코드를 다시 실행하면, 못 올린 사본을 먼저 올립니다.\n")
  cat("   오류 기록:", file.path(LOCAL_DIR, "drive_errors.log"), "\n")
  FALSE
}

# ---- 엑셀 읽기와 누적 패널 ----------------------------------------------------------
read_sheet <- function(path, sheet)
  as.data.frame(readxl::read_excel(path, sheet = sheet, guess_max = 100000, .name_repair = "minimal"),
                stringsAsFactors = FALSE)
xlsx_rows <- function(path, sheet = "data")                       # 열리면 행 수, 못 열면 NA
  tryCatch(nrow(read_sheet(path, sheet)), error = function(e) NA_integer_)
to_chr <- function(v) {
  if (is.character(v)) return(v)
  if (inherits(v, "POSIXt")) return(format(v, "%Y-%m-%d %H:%M:%S"))
  if (inherits(v, "Date")) return(format(v))
  if (is.numeric(v)) return(vapply(v, function(x) if (is.na(x)) NA_character_ else format(x, scientific = FALSE, digits = 15, trim = TRUE), ""))
  if (is.logical(v)) return(ifelse(is.na(v), NA_character_, ifelse(v, "TRUE", "FALSE")))
  as.character(v)
}
# 주차별 표를 이어 붙임 (같은 열의 형식이 주차마다 다르면 글자로 맞춤)
bind_weeks <- function(dfs) {
  dfs <- Filter(function(d) is.data.frame(d) && nrow(d) > 0, dfs)
  if (!length(dfs)) return(NULL)
  for (k in unique(unlist(lapply(dfs, names)))) {
    kinds <- unique(unlist(lapply(dfs, function(d) if (k %in% names(d) && !all(is.na(d[[k]]))) class(d[[k]])[1])))
    if (length(setdiff(kinds, c("numeric", "integer"))) > 0 && length(kinds) > 1)
      dfs <- lapply(dfs, function(d) { if (k %in% names(d)) d[[k]] <- to_chr(d[[k]]); d })
  }
  as.data.frame(dplyr::bind_rows(dfs), stringsAsFactors = FALSE)
}

# 누적 패널 갱신: 드라이브의 주차 엑셀 중 패널에 없거나 패널보다 새로 저장된 주차만 (다시) 넣음
#  → 기존 주차는 그대로 두고, 같은 기준일을 다시 실행해도 그 주차가 두 번 붙지 않음.
#  → 주차 엑셀 저장은 됐는데 패널 갱신만 실패했으면, 다음 실행 때 주차 엑셀을 읽어 패널을 복구.
update_panel <- function(rel, weekly_re, panel_name, week_col, week_of_name, prep, summarize) {
  if (DRV$off) return(invisible(TRUE))
  files <- tryCatch(remote_ls(rel), error = function(e) NULL)
  if (is.null(files)) { cat("※ 누적 패널 확인 실패: 드라이브 목록을 읽지 못했습니다 (다음 실행 때 다시 시도)\n"); return(invisible(FALSE)) }
  wk <- files[grepl(weekly_re, files$name) & !files$folder, , drop = FALSE]
  if (!nrow(wk)) return(invisible(TRUE))
  wk$week <- vapply(wk$name, week_of_name, "")
  pn <- files[files$name == panel_name & !files$folder, , drop = FALSE]
  old <- NULL
  if (nrow(pn)) {
    pp <- tryCatch(pull(rel, panel_name), error = function(e) NULL)
    if (is.null(pp)) { cat("※ 누적 패널을 내려받지 못했습니다 → 다음 실행 때 다시 갱신합니다.\n"); return(invisible(FALSE)) }
    old <- tryCatch(read_sheet(pp, "panel"), error = function(e) NULL)
    if (is.null(old)) cat("※ 기존 누적 패널을 열 수 없어 드라이브의 주차 엑셀들로 다시 만듭니다.\n")
  }
  if (!is.null(old) && week_col %in% names(old)) {
    old[[week_col]] <- to_chr(old[[week_col]])
    need <- wk[wk$modified > max(pn$modified) | !(wk$week %in% old[[week_col]]), , drop = FALSE]
  } else {
    old <- NULL; need <- wk
  }
  if (!nrow(need)) return(invisible(TRUE))
  adds <- list()
  for (i in seq_len(nrow(need))) {
    lp <- tryCatch(pull(rel, need$name[i]), error = function(e) NULL)
    d <- if (is.null(lp)) NULL else tryCatch(read_sheet(lp, "data"), error = function(e) NULL)
    if (is.null(d) || !nrow(d)) { cat("※ 주차 엑셀을 열 수 없어 패널에 넣지 못했습니다:", need$name[i], "\n"); next }
    adds[[length(adds) + 1]] <- prep(d, need$week[i])
  }
  if (!length(adds)) return(invisible(FALSE))
  added <- unique(unlist(lapply(adds, function(d) as.character(d[[week_col]]))))
  if (!is.null(old)) old <- old[!(old[[week_col]] %in% added), , drop = FALSE]
  panel <- bind_weeks(c(list(old), adds))
  panel <- panel[order(as.character(panel[[week_col]]), method = "radix"), , drop = FALSE]
  lp <- local_file(rel, panel_name); dir.create(dirname(lp), recursive = TRUE, showWarnings = FALSE)
  w <- tryCatch({ writexl::write_xlsx(list(panel = panel, summary = summarize(panel)), lp); TRUE },
                error = function(e) { cat("※ 누적 패널 파일을 쓰지 못했습니다:", conditionMessage(e), "\n"); FALSE })
  ok <- w && push(rel, panel_name)
  cat(sprintf("[누적 패널] %s: %s 반영 → 총 %d주차 %d행%s\n", panel_name, paste(sort(added), collapse = ", "),
              length(unique(panel[[week_col]])), nrow(panel), if (ok) "" else "  (저장 실패 → 다음 실행 때 다시 갱신)"))
  invisible(ok)
}

# 4. 요청 ------------------------------------------------------
UA <- "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"

domain_of <- function(url) str_match(url, "^https?://([^/]+)")[, 2]
base_of   <- function(url) str_match(url, "^(https?://[^/]+)")[, 2]
now_str   <- function() format(Sys.time(), "%Y-%m-%d %H:%M:%S", tz = "Asia/Seoul")   # 한국시간
or_na     <- function(x) if (is.null(x) || !length(x)) NA_character_ else as.character(x[1])

fetch_doc <- function(url, currency = NULL, scroll = FALSE) {
  if (USE_CHROME) {
    pg <- rvest::read_html_live(url)
    Sys.sleep(3)
    if (scroll) for (k in 1:6) { pg$scroll_by(top = 3000); Sys.sleep(1) }
    doc <- xml2::read_html(as.character(pg$html_elements("html")[[1]]))
    pg$session$close()
    return(list(status = 200L, doc = doc))
  }
  ck <- if (is.null(currency)) NULL else set_cookies(`i18n-prefs` = currency)
  r <- GET(url, user_agent(UA), timeout(30), ck,
           add_headers(`Accept-Language` = "en-US,en;q=0.9",
                       Accept = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"))
  list(status = status_code(r), doc = read_html(content(r, "text", encoding = "UTF-8")))
}

is_blocked <- function(res) {
  # 404(페이지 없음)는 차단이 아님. 아마존 404 화면에도 자동 접속 안내 문구가 들어 있어
  # 그 문구로는 판단하지 않고, 실제 로봇 확인 화면의 표시로만 판단합니다.
  if (res$status == 404) return(FALSE)
  if (res$status %in% c(403, 429, 503)) return(TRUE)
  low <- tolower(substr(as.character(res$doc), 1, 20000))
  any(str_detect(low, fixed(c("validatecaptcha", "robot check",
                              "enter the characters you see below",
                              "type the characters you see in this image",
                              "click the button below to continue shopping",
                              "not a robot"))))
}

polite_sleep <- function(a = DELAY[1], b = DELAY[2]) Sys.sleep(runif(1, a, b))

N_REQ <- 0; STOP <- FALSE; COUNTRY_BLOCKED <- FALSE; SAMPLE_SAVED <- FALSE
DETAIL_BLOCKED <- character()   # 책 정보 단계에서 80분 뒤에도 막혀 남은 나라

# 페이지 요청. 차단되면 기다리지 않고 바로 포기(COUNTRY_BLOCKED = TRUE) → 그 시장·나라는 미루고 다음으로
#  (쉬었다가 다시 시도하는 것은 한 바퀴를 다 돈 뒤 COOLDOWN_MIN분 쉬고, 막혔던 것만)
get_page <- function(url, currency = NULL, scroll = FALSE) {
  errs <- 0
  repeat {
    if (N_REQ > 0 && N_REQ %% BREAK_EVERY == 0) {
      s <- runif(1, BREAK_SEC[1], BREAK_SEC[2])
      cat(sprintf("   ... %d번 요청 → %.0f분 휴식\n", N_REQ, s / 60)); Sys.sleep(s)
    }
    N_REQ <<- N_REQ + 1
    res <- tryCatch(fetch_doc(url, currency, scroll), error = function(e) NULL)
    if (is.null(res)) {                 # 네트워크 오류: 5번까지 재시도 후 이 페이지는 건너뜀
      errs <- errs + 1
      if (errs >= 5) { cat("   요청 오류 반복 → 건너뜀:", url, "\n"); return(NULL) }
      Sys.sleep(15); next
    }
    if (!is_blocked(res)) return(res)

    if (!SAMPLE_SAVED) {                # 차단 화면 1개를 저장해 두면 원인 확인에 쓸 수 있음
      try(xml2::write_html(res$doc, file.path(LOCAL_DIR, "blocked_sample.html")), silent = TRUE); SAMPLE_SAVED <<- TRUE
    }
    COUNTRY_BLOCKED <<- TRUE
    return(NULL)
  }
}

# 중간 저장 파일 쓰기: 임시 파일에 쓴 뒤 바꿔치기 (저장 도중 멈춰도 기존 파일이 깨지지 않게)
save_cache <- function(obj, path) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  suspendInterrupts({
    tmp <- paste0(path, ".tmp")
    saveRDS(obj, tmp)
    ok <- FALSE
    for (k in 1:5) {                    # 백신 등이 잠깐 파일을 잡고 있으면 조금 기다렸다 다시
      if (file.rename(tmp, path)) { ok <- TRUE; break }
      Sys.sleep(1)
    }
    if (!ok && file.copy(tmp, path, overwrite = TRUE)) { ok <- TRUE; unlink(tmp) }
    if (!ok) cat("   (중간 저장 파일을 쓰지 못했습니다 → 다음 저장 때 다시 시도:", path, ")\n")
  })
  invisible(ok)
}

# 5. 공통 텍스트 도우미 ----------------------------------------
clean <- function(x) {
  if (length(x) == 0 || is.na(x[1])) return(NA_character_)
  x <- str_replace_all(x[1], "[\\u200e\\u200f\\u202a-\\u202e]", "")
  x <- str_squish(x)
  x <- str_replace_all(x, "^[:\\s]+|[:\\s]+$", "")
  if (nzchar(x)) x else NA_character_
}
txt <- function(node, css) clean(html_text(html_element(node, css)))
first_txt <- function(node, csss) {
  for (css in csss) { v <- txt(node, css); if (!is.na(v)) return(v) }
  NA_character_
}
# 숫자만 남겨 정수로 (1.234 / 1,234 / 1 234 모두 처리)
to_int <- function(x) {
  if (is.na(x)) return(NA_integer_)
  d <- gsub("\\D", "", x)
  if (nzchar(d)) as.integer(d) else NA_integer_
}
# 평점: "4.8 out of 5", "4,8 von 5", "5つ星のうち4.6" 모두 처리
parse_rating <- function(x) {
  if (is.na(x)) return(NA_real_)
  v <- str_extract_all(x, "\\d+[.,]\\d+")[[1]]
  if (!length(v)) return(NA_real_)
  as.numeric(sub(",", ".", v[1]))
}
# 가격 문자열 → 숫자 ("$9.99", "9,99 €", "¥1,320", "1.234,56 zł")
parse_price <- function(x) {
  if (is.na(x)) return(NA_real_)
  s <- str_extract(x, "\\d[\\d.,\\s\\u00a0\\u202f]*")
  if (is.na(s)) return(NA_real_)
  s <- str_remove_all(s, "[\\s\\u00a0\\u202f]")
  s <- sub("[.,]$", "", s)
  if (grepl("[.,]\\d{1,2}$", s)) {
    n <- nchar(s); cut <- regexpr("[.,]\\d{1,2}$", s)
    as.numeric(paste0(gsub("[.,]", "", substr(s, 1, cut - 1)), ".", substr(s, cut + 1, n)))
  } else as.numeric(gsub("[.,]", "", s))
}

# 6. 1단계: 베스트셀러 목록(순위표) ----------------------------
page2_url <- function(url) {
  base <- sub("\\?.*$", "", url)
  paste0(base, "?ie=UTF8&pg=2")
}

parse_list_page <- function(doc) {
  # (a) 페이지에 숨어 있는 순위 목록(JSON) — 50개 전부 들어 있음
  ranks <- tibble(asin = character(), rank = integer())
  for (n in html_elements(doc, "[data-client-recs-list]")) {
    js <- tryCatch(jsonlite::fromJSON(html_attr(n, "data-client-recs-list"), simplifyVector = FALSE),
                   error = function(e) NULL)
    if (is.null(js)) next
    for (it in js) {
      rk <- it$metadataMap[["render.zg.rank"]]
      if (!is.null(it$id) && !is.null(rk)) ranks <- add_row(ranks, asin = it$id, rank = as.integer(rk))
    }
  }
  # (b) 화면에 그려진 카드 (보통 앞쪽 30개 정도 — 제목·가격 보조용)
  cards <- html_elements(doc, "#gridItemRoot, div[id^='p13n-asin-index-']")
  card_df <- bind_rows(lapply(cards, function(cd) {
    a <- html_attr(html_element(cd, "[data-asin]"), "data-asin")
    if (is.na(a)) a <- str_match(html_attr(html_element(cd, "a[href*='/dp/']"), "href"), "/dp/([A-Z0-9]{10})")[, 2]
    if (is.na(a)) return(NULL)
    tibble(asin = a,
           card_rank   = to_int(txt(cd, ".zg-bdg-text")),
           list_title  = clean(coalesce(html_attr(html_element(cd, "img"), "alt"),
                                        html_text(html_element(cd, "[class*='line-clamp']")))),
           list_author = first_txt(cd, c(".a-size-small.a-link-child", "div.a-row.a-size-small")),
           list_rating = parse_rating(txt(cd, ".a-icon-alt")),
           # 소수점까지 온전한 가격(.a-offscreen)을 먼저 읽음 (예전엔 $31.74가 $3174로 읽히는 경우가 있었음)
           list_price  = first_txt(cd, c(".a-price .a-offscreen", "[class*='p13n-sc-price']", ".a-color-price")))
  }))
  if (nrow(ranks) == 0 && nrow(card_df) > 0) {           # JSON이 없으면 카드 순위로 대체
    ranks <- card_df |> filter(!is.na(card_rank)) |> transmute(asin, rank = card_rank)
  }
  if (nrow(card_df)) ranks <- left_join(distinct(ranks, asin, .keep_all = TRUE),
                                        distinct(select(card_df, -card_rank), asin, .keep_all = TRUE), by = "asin")
  ranks
}

# ---- 시장·페이지별 순위 (2·3번 공통) ----------------------------------------------
#  amz_lists_<기준일>.rds = 나라별 순위표(예전과 같은 형식) + 아래 정보를 함께 저장
#   - 순위표 열 추가: list_page(1·2페이지), page_collected_at(그 페이지 확보 시각), rank_source(crawler/html)
#   - attr "rank_pages": 시장·페이지별 상태(ok/missing)·요청 횟수·확보 시각·출처·마지막 오류
#   - attr "rank_fixed_at": 모든 순위를 확보해 이 주의 기준 순위로 고정한 시각 (이후 순위는 바꾸지 않음)
PAGE_SIZE <- 50
page_of     <- function(rank) as.integer(ceiling(rank / PAGE_SIZE))
page_url_of <- function(tg, pg) if (pg == 1) tg$list_url else page2_url(tg$list_url)
page_label  <- function(pg) sprintf("%d페이지(%d~%d위)", pg, (pg - 1) * PAGE_SIZE + 1, pg * PAGE_SIZE)

rank_pages_of <- function(lists, targets) {
  base <- data.frame(code = rep(targets$code, each = 2), page = rep(1:2, nrow(targets)), stringsAsFactors = FALSE)
  base$url <- vapply(seq_len(nrow(base)), function(i) page_url_of(targets[targets$code == base$code[i], ], base$page[i]), "")
  rp <- attr(lists, "rank_pages")
  if (is.null(rp)) {                                    # 예전 형식 rds(나라별 표만 있음) → 표 내용으로 상태를 만듦
    rp <- base
    rp$status <- "missing"; rp$attempts <- 0L
    rp$collected_at <- NA_character_; rp$source <- NA_character_; rp$last_error <- NA_character_
    for (cd in intersect(names(lists), targets$code)) {
      df <- lists[[cd]]
      for (pg in 1:2) {
        rows <- if ("list_page" %in% names(df)) df$list_page == pg else page_of(df$rank) == pg
        if (any(rows) || isTRUE(attr(df, "complete"))) {
          i <- rp$code == cd & rp$page == pg
          rp$status[i] <- "ok"
          rp$collected_at[i] <- attr(df, "collected_at") %||% NA_character_
          rp$source[i] <- if (identical(attr(df, "source"), "browser")) "html" else "crawler"
        }
      }
    }
    return(rp)
  }
  rp$url <- NULL
  out <- merge(base, rp, by = c("code", "page"), all.x = TRUE, sort = FALSE)
  out$status[is.na(out$status)] <- "missing"
  out$attempts[is.na(out$attempts)] <- 0L
  out[order(match(out$code, targets$code), out$page),
      c("code", "page", "url", "status", "attempts", "collected_at", "source", "last_error")]
}

# 예전 형식 표에 페이지·시각·출처 열을 채움
with_page_cols <- function(df) {
  if (is.null(df)) return(NULL)
  if (!"list_page" %in% names(df)) df$list_page <- page_of(df$rank)
  if (!"page_collected_at" %in% names(df)) df$page_collected_at <- attr(df, "collected_at") %||% NA_character_
  if (!"rank_source" %in% names(df)) df$rank_source <- if (identical(attr(df, "source"), "browser")) "html" else "crawler"
  df
}
finish_country <- function(new) {
  ts <- sort(stats::na.omit(new$page_collected_at))
  attr(new, "collected_at") <- if (length(ts)) ts[1] else NA_character_   # 나라 순위 확보 시각(가장 이른 페이지)
  attr(new, "complete") <- all(1:2 %in% new$list_page)
  if (any(new$rank_source == "html", na.rm = TRUE)) attr(new, "source") <- "browser"
  new
}

# 순위표 한 페이지를 받아 순위와 확보 시각을 바로 저장 → "ok" / "blocked" / "error" / "empty"
#  - 이미 확보한 다른 페이지의 순위는 그대로 두고, 같은 책이 겹치면 먼저 확보한 쪽을 남김
rank_page <- function(tg, pg) {
  i <- which(RP$code == tg$code & RP$page == pg)
  RP$attempts[i] <<- RP$attempts[i] + 1L
  t0 <- now_str()
  res <- get_page(RP$url[i], tg$currency, scroll = TRUE)
  if (is.null(res)) {
    RP$last_error[i] <<- if (COUNTRY_BLOCKED) "차단" else "요청 오류"
    save_lists()
    return(if (COUNTRY_BLOCKED) "blocked" else "error")
  }
  df <- parse_list_page(res$doc)
  df <- df[!is.na(df$rank) & page_of(df$rank) == pg, , drop = FALSE]
  cat(sprintf("   목록 %d페이지: %d개\n", pg, nrow(df)))
  if (!nrow(df)) { RP$last_error[i] <<- "순위를 읽지 못함"; save_lists(); return("empty") }
  df$list_page <- pg; df$page_collected_at <- t0; df$rank_source <- "crawler"
  old <- with_page_cols(lists[[tg$code]])
  new <- if (is.null(old)) df else bind_rows(old[old$list_page != pg, , drop = FALSE], df)
  new <- new |> distinct(asin, .keep_all = TRUE) |> arrange(rank)
  lists[[tg$code]] <<- finish_country(new)
  RP$status[i] <<- "ok"; RP$collected_at[i] <<- t0; RP$source[i] <<- "crawler"; RP$last_error[i] <<- NA_character_
  CHANGED <<- TRUE
  save_lists()
  "ok"
}

# 순위 RDS 저장: 내 컴퓨터 사본 → 구글 드라이브 (같은 목요일 이름의 파일을 계속 갱신)
save_lists <- function() {
  obj <- lists
  attr(obj, "rank_pages") <- RP
  attr(obj, "base_date") <- WAVE
  save_cache(obj, LIST_LOCAL)
  sync_rds(LIST_NAME)
}
sync_rds <- function(name) {
  if (file.path(REL$amazon_rds, name) %in% DRV$conflict) return(invisible(FALSE))   # 이미 충돌 → 내 사본만 저장
  ok <- push(REL$amazon_rds, name, guard = TRUE)
  if (!ok && length(DRV$conflict) && !STOP) {
    cat("   → 드라이브의 RDS가 다른 곳에서 바뀌어 이번 실행을 멈춥니다. 이 2번 코드를 다시 실행하세요.\n")
    STOP <<- TRUE
  }
  invisible(ok)
}

# 빠진 순위 페이지와 담당자가 HTML로 저장할 주소 표시
report_missing <- function() {
  m <- RP[RP$status != "ok", , drop = FALSE]
  if (!nrow(m)) return(invisible(0L))
  cat(sprintf("\n[순위 누락] %d개 시장 · %d페이지의 순위를 받지 못했습니다 → 책 상세정보 수집은 시작하지 않습니다.\n",
              length(unique(m$code)), nrow(m)))
  for (i in seq_len(nrow(m)))
    cat(sprintf("  - %s(%s) %s  [이번 주 누적 시도 %d회%s]\n      %s\n",
                TARGETS$country[TARGETS$code == m$code[i]], m$code[i], page_label(m$page[i]), m$attempts[i],
                if (!is.na(m$last_error[i])) paste0(", 마지막: ", m$last_error[i]) else "", m$url[i]))
  if (TEST_MODE || live_ok(BASE)) {
    cat("담당자 할 일 (오늘 목요일 안에):\n",
        " 1) 위 주소를 크롬에서 열고 Ctrl+S → 파일 형식 '웹페이지, HTML만'으로 저장 (페이지마다 파일 1개)\n",
        " 2) 저장한 파일을 구글 드라이브 Comic_DB/amazon/check_missing_HTML/ 폴더에 넣기\n",
        " 3) 3번 코드(HTML 보완)를 실행한 뒤 이 2번 코드를 다시 실행 → 순위를 고정하고 책 정보 수집으로 이어갑니다\n",
        " (HTML 없이 이 2번만 다시 실행해도, 오늘 안이면 빠진 페이지만 다시 시도합니다)\n")
  } else {
    cat(sprintf(paste0("기준일(%s, 목) 당일이 지나 실시간 순위로는 채우지 않습니다.\n",
                       "  목요일에 저장해 둔 HTML이 있으면 드라이브 Comic_DB/amazon/check_missing_HTML/ 에 넣고 3번 → 2번 순서로 실행하세요.\n"),
                format(BASE)))
  }
  invisible(nrow(m))
}

# 7. 2단계: 상품 페이지 파싱 -----------------------------------
# 상세 항목 이름을 언어와 상관없이 같은 열로 모으기 위한 사전
KEYMAP <- list(
  publisher        = "publisher|herausgeber|verlag|\\u00e9diteur|editore|editorial|editora|uitgever|f\\u00f6rlag|wydawca|yay\\u0131nc\\u0131|\\u51fa\\u7248\\u793e",
  publication_date = "publication date|erscheinungstermin|date de publication|data di pubblicazione|fecha de publicaci\\u00f3n|data da publica\\u00e7\\u00e3o|publicatiedatum|utgivningsdatum|publiceringsdatum|data wydania|data publikacji|yay\\u0131n tarihi|\\u767a\\u58f2\\u65e5",
  language         = "^language|sprache|langue|lingua|idioma|taal|spr\\u00e5k|j\\u0119zyk|^dil|\\u8a00\\u8a9e",
  print_length     = "print length|seitenzahl|nombre de pages|lunghezza stampa|longitud de impresi\\u00f3n|n\\u00famero de p\\u00e1ginas|aantal pagina|antal sidor|liczba stron|wersji drukowanej|sayfa|\\u672c\\u306e\\u9577\\u3055|pages",
  isbn_10          = "isbn-10",
  isbn_13          = "isbn-13",
  reading_age      = "reading age|lesealter|\\u00e2ge de lecture|et\\u00e0 di lettura|edad de lectura|idade de leitura|leesleeftijd|l\\u00e4s\\u00e5lder|wiek czytelnika|okuma ya\\u015f\\u0131",
  dimensions       = "dimensions|abmessungen|dimensioni|dimensiones|dimens\\u00f5es|afmetingen|m\\u00e5tt|wymiary|boyutlar|\\u5bf8\\u6cd5|\\u30b5\\u30a4\\u30ba",
  bsr              = "best ?sellers? rank|amazon bestseller|bestseller-rang|classement des meilleures ventes|posizione nella classifica|clasificaci\\u00f3n en los m\\u00e1s vendidos|ranking dos mais vendidos|plaats in bestseller|rangordning|ranking najlepiej|en \\u00e7ok satanlar|\\u58f2\\u308c\\u7b4b\\u30e9\\u30f3\\u30ad\\u30f3\\u30b0"
)
# 고객 리뷰 항목은 상세 원문(details_raw)에서 뺌
REVIEW_KEYS <- "customer review|kundenrezension|commentaires client|recensioni|opiniones|avalia|recensies|recensioner|opinie|recenzje|de\\u011ferlendirme|\\u30ab\\u30b9\\u30bf\\u30de\\u30fc\\u30ec\\u30d3\\u30e5\\u30fc"

# 판매순위: "#2 in Books", "2 in Books"(영국 등), "Nr. 2 in Bücher", "nº 2 en Libros", "Pozycja 2 w kategorii Książki" 등
#  - "(See Top 100 in Books)" 같은 안내가 붙은 첫 항목이 전체 순위(bsr_overall)
#  - 그 안내가 없으면(예: 일본 전자책) 전체 순위가 없는 것 → 하위 분류(bsr_sub1~3)에만 넣음
parse_bsr <- function(bsr) {
  out <- list()
  if (is.na(bsr)) return(out)
  has_overall <- str_detect(bsr, "\\([^)]*100[^)]*\\)")
  s <- str_remove_all(bsr, "\\([^)]*100[^)]*\\)")
  s <- str_replace_all(s, "(?i)(?:#|\\bnr\\.?|\\bno\\.|\\bn\\.?\\s?[\\u00b0\\u00ba]|\\bn\\.|\\bpozycja)\\s*(?=\\d)", " ")
  s <- str_squish(s)
  num <- "\\d[\\d.,]*(?:\\s\\d{3})*"
  con <- "(?:w kategorii|in|en|em|i|w|op|da|-)"
  m <- str_match_all(s, paste0("(", num, ")\\s+", con, "\\s+(.+?)(?=\\s+", num, "\\s+", con, "\\s|$)"))[[1]]
  cols <- c(if (has_overall) "bsr_overall", "bsr_sub1", "bsr_sub2", "bsr_sub3")
  for (i in seq_len(min(nrow(m), length(cols)))) {
    out[[cols[i]]] <- to_int(m[i, 2])
    out[[paste0(cols[i], "_category")]] <- clean(m[i, 3])
  }
  out
}

parse_product <- function(doc) {
  xml2::xml_remove(html_elements(doc, "script, style"))
  d <- list()
  d$title    <- first_txt(doc, c("#productTitle", "#ebooksProductTitle"))
  d$subtitle <- txt(doc, "#productSubtitle")

  au <- html_elements(doc, "#bylineInfo span.author")
  people <- vapply(au, function(n) {
    nm <- clean(html_text(html_element(n, "a")))
    rl <- clean(html_text(html_element(n, ".contribution")))
    if (is.na(nm)) "" else str_remove(str_squish(paste(nm, ifelse(is.na(rl), "", rl))), ",$")
  }, character(1))
  people <- people[nzchar(people)]
  d$contributors <- if (length(people)) paste(people, collapse = "; ") else NA_character_

  d$rating <- parse_rating(coalesce(html_attr(html_element(doc, "#acrPopover"), "title"),
                                    txt(doc, "#acrPopover .a-icon-alt")))
  d$review_count <- to_int(txt(doc, "#acrCustomerReviewText"))

  d$price <- first_txt(doc, c(
    "#corePriceDisplay_desktop_feature_div .a-price .a-offscreen",
    "#corePrice_feature_div .a-price .a-offscreen",
    "#tmm-grid-swatch-SELECTED .slot-price", "#tmmSwatches .selected .slot-price",
    "#kindle-price", "#price", "span.a-price span.a-offscreen"))
  d$price_value <- parse_price(d$price)
  sw <- html_elements(doc, "#tmmSwatches [id^='tmm-grid-swatch'], #tmmSwatches li.swatchElement")
  fm <- vapply(sw, function(n) {
    nm <- first_txt(n, c(".slot-title", ".a-button-text span"))
    pr <- first_txt(n, c(".slot-price", ".a-color-price"))
    if (is.na(nm)) "" else paste0(nm, ": ", ifelse(is.na(pr), "", pr))
  }, character(1))
  fm <- unique(fm[nzchar(fm)])
  d$formats <- if (length(fm)) paste(fm, collapse = " | ") else NA_character_

  d$series      <- first_txt(doc, c("#seriesBulletWidget_feature_div a",
                                    "#rpi-attribute-book_details-series .rpi-attribute-value"))
  d$description <- first_txt(doc, c("#bookDescription_feature_div", "#productDescription"))
  img <- html_element(doc, "#landingImage, #imgBlkFront, #ebooksImgBlkFront")
  d$image_url   <- coalesce(html_attr(img, "data-old-hires"), html_attr(img, "src"))
  bc <- html_text(html_elements(doc, "#wayfinding-breadcrumbs_feature_div a"))
  d$breadcrumb  <- if (length(bc)) paste(str_squish(bc), collapse = " > ") else NA_character_
  d$availability <- txt(doc, "#availability")

  # Product details 영역 전체 수집
  details <- list()
  add <- function(k, v) if (!is.na(k) && !is.na(v) && is.null(details[[k]])) details[[k]] <<- v
  for (li in html_elements(doc, "#detailBullets_feature_div li, #detailBulletsWrapper_feature_div li")) {
    k <- html_element(li, "span.a-text-bold")
    if (is.na(k)) next
    kraw <- html_text(k)
    add(clean(kraw), clean(str_replace(html_text(li), fixed(kraw), "")))
  }
  for (tr in html_elements(doc, "table[id^='productDetails'] tr")) add(txt(tr, "th"), txt(tr, "td"))
  for (n in html_elements(doc, "#rich_product_information [id^='rpi-attribute']")) {
    add(txt(n, ".rpi-attribute-label"), txt(n, ".rpi-attribute-value"))
  }
  details <- details[!str_detect(names(details), "^(Book|Part|Band|Tome|Volume|Libro|Livro|Deel|Del|Tom|Cilt) \\d+")]

  # 언어 상관없이 표준 열로 매핑
  for (f in names(KEYMAP)) {
    hit <- names(details)[str_detect(tolower(names(details)), KEYMAP[[f]])]
    if (f != "bsr") d[[f]] <- if (length(hit)) details[[hit[1]]] else NA_character_
    else if (length(hit)) { d$bsr_raw <- details[[hit[1]]]; d <- c(d, parse_bsr(d$bsr_raw)) }
  }
  d$pages <- to_int(str_extract(d$print_length, "\\d[\\d.,]*"))
  d$isbn_13 <- gsub("[^0-9X]", "", d$isbn_13)
  d$isbn_10 <- gsub("[^0-9X]", "", d$isbn_10)
  keep <- details[!str_detect(tolower(names(details)), REVIEW_KEYS)]
  d$details_raw <- if (length(keep)) paste(names(keep), keep, sep = ": ", collapse = " | ") else NA_character_
  d$has_details <- length(details) > 0
  d
}

product_url <- function(tg, asin) {
  paste0(base_of(tg$list_url), if (isTRUE(tg$en)) "/-/en" else "", "/dp/", asin)
}

# 다 받은 책인지: 상세 정보가 있거나, 없는 페이지(404)거나, 3번 시도한 책
is_done <- function(prev) {
  if (is.null(prev)) return(FALSE)
  tries <- if (is.null(prev$tries)) 0 else prev$tries
  tries >= 3 || identical(or_na(prev$http_status), "404") ||
    (!is.na(or_na(prev$title)) && isTRUE(prev$has_details))
}

# 예전 버전에서 항목 이름을 못 알아봐 비어 있던 열(일본 판매순위, 폴란드 출간일·쪽수 등)을
# 상세 원문(details_raw)에서 다시 채움 → 이미 받은 데이터에도 적용됨
remap_from_raw <- function(r) {
  raw <- or_na(r$details_raw)
  if (is.na(raw)) return(r)
  p <- str_split(raw, fixed(" | "))[[1]]
  k <- tolower(str_trim(str_extract(p, "^[^:]+")))
  v <- str_trim(str_remove(p, "^[^:]+:\\s*"))
  rv <- !is.na(k) & str_detect(k, REVIEW_KEYS)
  if (any(rv)) { r$details_raw <- paste(p[!rv], collapse = " | "); k[rv] <- NA }
  for (f in names(KEYMAP)) {
    col <- if (f == "bsr") "bsr_raw" else f
    cur <- or_na(r[[col]])
    if (!is.na(cur) && nzchar(cur)) next
    hit <- which(!is.na(k) & str_detect(k, KEYMAP[[f]]))
    if (length(hit)) r[[col]] <- v[hit[1]]
  }
  if (is.na(or_na(r$pages))) r$pages <- to_int(str_extract(or_na(r$print_length), "\\d[\\d.,]*"))
  for (f in c("isbn_10", "isbn_13")) if (!is.na(or_na(r[[f]]))) r[[f]] <- gsub("[^0-9X]", "", r[[f]])
  r
}

# 8. 결과 만들기 & 저장 ----------------------------------------
# 한 웨이브의 순위표와 책 정보를 합쳐 표로 만듦
build_output <- function(lists, details, wave) {
  if (!length(lists)) return(NULL)
  rank_tbl <- bind_rows(lapply(names(lists), function(cd) {
    x <- lists[[cd]]
    mutate(x, code = cd, ranking_collected_at = or_na(attr(x, "collected_at")))
  })) |>
    inner_join(select(TARGETS, platform, country, code, currency, list_url), by = "code") |>
    mutate(asin_type = ifelse(str_starts(asin, "B"), "digital(B0)", "ISBN-10"))
  for (cl in c("list_title", "list_author", "list_rating", "list_price"))
    if (!cl %in% names(rank_tbl)) rank_tbl[[cl]] <- NA

  det_tbl <- if (length(details)) bind_rows(lapply(details, function(r) {
    r <- remap_from_raw(r)
    r$has_details <- NULL; r$tries <- NULL
    r <- r[!grepl("^bsr_(overall|sub\\d)", names(r))]          # 판매순위 숫자는 원문에서 다시 계산
    braw <- or_na(r$bsr_raw)
    if (!is.na(braw)) r <- c(r, parse_bsr(braw))
    as_tibble(lapply(r, function(v) if (length(v) == 0) NA else v[1]))
  })) else tibble(code = character(), asin = character())

  out <- left_join(rank_tbl, det_tbl, by = c("code", "asin"))
  for (cl in c("title", "publisher", "detail_fetched_at")) if (!cl %in% names(out)) out[[cl]] <- NA
  out <- out |>
    mutate(wave = wave,
           title_final = coalesce(as.character(title), list_title),
           collected_at = format(Sys.time(), "%Y-%m-%d %H:%M", tz = "Asia/Seoul")) |>     # 이 파일을 만든 시각
    relocate(wave, platform, country, code, currency, rank, asin, title_final,
             ranking_collected_at, detail_fetched_at) |>
    arrange(match(code, TARGETS$code), rank)

  summary_tbl <- out |>
    group_by(wave, country, code) |>
    summarise(ranked = n(),
              ranking_collected_at = first(ranking_collected_at),
              with_title = sum(!is.na(title_final)),
              with_details = sum(!is.na(publisher)),
              .groups = "drop") |>
    arrange(match(code, TARGETS$code))
  list(out = out, summary = summary_tbl)
}

# 이 주차 원자료 엑셀(amazon_top100_YYMMDD.xlsx: data·summary 시트)을 만들어 구글 드라이브에 저장
save_week_excel <- function() {
  res <- build_output(lists, details, WAVE)
  if (is.null(res)) { cat("   저장할 순위표가 없습니다.\n"); return(FALSE) }
  lp <- local_file(REL$amazon_raw, XLSX_NAME)
  dir.create(dirname(lp), recursive = TRUE, showWarnings = FALSE)
  tmp <- sub("\\.xlsx$", ".writing.xlsx", lp)
  ok <- tryCatch({ writexl::write_xlsx(list(data = res$out, summary = res$summary), tmp)
                   file.copy(tmp, lp, overwrite = TRUE) },
                 error = function(e) { cat("※ 엑셀 파일을 쓰지 못했습니다:", conditionMessage(e), "\n"); FALSE })
  unlink(tmp)
  if (!isTRUE(ok)) { DRV$failed <- unique(c(DRV$failed, file.path(REL$amazon_raw, XLSX_NAME))); return(FALSE) }
  print(res$summary |> select(-wave), n = 30)
  pushed <- push(REL$amazon_raw, XLSX_NAME)
  cat(sprintf("   [저장] %s  (순위 %d행 · 책 정보 %d)%s\n", XLSX_NAME, nrow(res$out), sum(!is.na(res$out$publisher)),
              if (DRV$off) paste0(" → ", lp) else if (pushed) " → 구글 드라이브 amazon/amazon_rawdata/" else ""))
  pushed
}

# 누적 패널(amazon_top100_panel.xlsx): 드라이브 amazon_rawdata 의 주차 엑셀을 모아 갱신
#  (주차 = wave 열, 예: 20261210. 같은 주차를 다시 넣으면 그 주차 행을 바꿔 넣음)
update_amazon_panel <- function() update_panel(
  REL$amazon_raw, "^amazon_top100_\\d{6}\\.xlsx$", PANEL_NAME, "wave",
  week_of_name = function(f) paste0("20", sub("^amazon_top100_(\\d{6})\\.xlsx$", "\\1", f)),
  prep = function(d, wk) { d$wave <- wk; d[, c("wave", setdiff(names(d), "wave")), drop = FALSE] },
  summarize = function(p) {
    for (cl in c("country", "code", "ranking_collected_at", "title_final", "publisher")) if (!cl %in% names(p)) p[[cl]] <- NA
    p |> group_by(wave, country, code) |>
      summarise(ranked = n(), ranking_collected_at = first(ranking_collected_at),
                with_title = sum(!is.na(title_final)), with_details = sum(!is.na(publisher)), .groups = "drop") |>
      arrange(wave, match(code, TARGETS$code))
  })

# 9. 실행 ------------------------------------------------------
#  (오류나 Esc로 멈춰도 RStudio 디버거가 열리지 않도록 실행부 전체를 run_safely 로 감쌈)
run_safely({
if (TEST_MODE) { COUNTRIES <- c("us", "영국", "일본"); TOP_N <- 5 }

if (!is.null(COUNTRIES) && length(setdiff(COUNTRIES, TARGETS$country)))
  stop("COUNTRIES에 목록에 없는 나라 이름이 있습니다: ", paste(setdiff(COUNTRIES, TARGETS$country), collapse = ", "),
       "\n  (TARGETS의 country 열과 똑같이 써 주세요. 예: \"일본\", \"us\")", call. = FALSE)

# 기준일(목요일) → 파일 이름
bd   <- if (TEST_MODE) list(date = kst_today(), auto = FALSE, expired = FALSE) else resolve_base_date(BASE_DATE, NEW_WAVE_DAYS)
BASE <- bd$date
WAVE <- if (TEST_MODE) "TEST" else format(BASE, "%Y%m%d")       # RDS 이름과 엑셀 wave 열 (예: 20261210)
LIST_NAME    <- paste0("amz_lists_", WAVE, ".rds")
DETAIL_NAME  <- paste0("amz_details_", WAVE, ".rds")
XLSX_NAME    <- paste0("amazon_top100_", if (TEST_MODE) "TEST" else yymmdd(BASE), ".xlsx")
PANEL_NAME   <- "amazon_top100_panel.xlsx"
LIST_LOCAL   <- local_file(REL$amazon_rds, LIST_NAME)
DETAIL_LOCAL <- local_file(REL$amazon_rds, DETAIL_NAME)
LIVE <- function() TEST_MODE || live_ok(BASE)                    # 실시간 순위는 기준일(목) 당일에만

if (!TEST_MODE) check_old_base(bd)
drive_connect(off = TEST_MODE)
flush_pending(c(REL$amazon_rds, REL$amazon_raw))                 # 지난번에 못 올린 사본이 있으면 먼저 올림
cat(sprintf("기준일 %s(%s)%s | 오늘 %s(%s) 한국시간\n", format(BASE), wday_ko(BASE), if (TEST_MODE) " [시험]" else "",
            format(kst_today()), wday_ko(kst_today())))

targets_detail <- if (is.null(COUNTRIES)) TARGETS else filter(TARGETS, country %in% COUNTRIES)
targets_rank   <- if (TEST_MODE) targets_detail else TARGETS   # 순위표는 항상 전체 시장을 한꺼번에

RUN <- TRUE; CHANGED <- FALSE
if (bd$expired) {
  have_xlsx <- !is.null(tryCatch(remote_find(REL$amazon_raw, XLSX_NAME), error = function(e) NULL))
  if (have_xlsx) {
    cat(sprintf("지난 목요일(%s) 주차는 이미 완료되었습니다 (%s).\n새 주차는 %s(목)에 이 파일을 그대로 실행하면 시작합니다.\n",
                format(BASE), XLSX_NAME, format(BASE + 7)))
  } else {
    cat(sprintf(paste0("지난 목요일(%s) 주차가 아직 끝나지 않았지만, 목요일로부터 %d일이 지나 자동으로 이어받지 않습니다.\n",
                       "  - 마저 받으려면 설정에서 BASE_DATE <- \"%s\" 로 바꿔 실행하세요 (순위는 그대로, 책 정보만 이어받음).\n",
                       "  - 새 주차는 %s(목)에 BASE_DATE <- \"auto\" 그대로 실행하면 시작합니다.\n"),
                format(BASE), NEW_WAVE_DAYS, format(BASE), format(BASE + 7)))
  }
  update_amazon_panel()             # 전에 패널 갱신만 실패했으면 여기서 복구
  drive_report()
  RUN <- FALSE
}

if (RUN) {
  # 드라이브에서 이 기준일의 최신 RDS를 읽음 (없으면 새로 시작)
  lp <- pull(REL$amazon_rds, LIST_NAME)
  dp <- pull(REL$amazon_rds, DETAIL_NAME)
  lists   <- if (!is.null(lp)) readRDS(lp) else list()
  details <- if (!is.null(dp)) readRDS(dp) else list()
  if (!is.null(attr(lists, "base_date")) && !identical(attr(lists, "base_date"), WAVE))
    stop("순위 RDS의 기준일(", attr(lists, "base_date"), ")이 이번 기준일(", WAVE, ")과 다릅니다: ", LIST_NAME, call. = FALSE)
  bk <- file.path(LOCAL_DIR, REL$amazon_rds, "backup")          # 만일을 위해 실행 전 상태를 내 컴퓨터에 백업
  for (p in c(lp, dp)) {
    dir.create(bk, recursive = TRUE, showWarnings = FALSE)
    file.copy(p, file.path(bk, sub("\\.rds$", "_backup.rds", basename(p))), overwrite = TRUE)
  }
  lists[] <- lapply(lists, with_page_cols)                       # 예전 형식 rds도 페이지·시각·출처 열을 채움
  RP <- rank_pages_of(lists, targets_rank)                       # 시장·페이지별 순위 확보 상태
  fixed <- !is.null(attr(lists, "rank_fixed_at"))

  cat(sprintf("순위표 %d/%d페이지 확보%s | 저장된 책 정보 %d권 | 내 컴퓨터 사본: %s\n",
              sum(RP$status == "ok"), nrow(RP),
              if (fixed) sprintf(" (기준 순위 고정 %s)", attr(lists, "rank_fixed_at")) else "",
              length(details), LOCAL_DIR))

  interrupted <- FALSE; err_msg <- NULL
  tryCatch({
    ## 1단계: 순위표 (기준일 당일에만, 빠진 시장·페이지만) --------------
    if (fixed) {
      cat("\n[1단계] 이 주의 기준 순위는 이미 고정되어 있습니다 → 순위표는 다시 받지 않습니다.\n")
    } else if (any(RP$status != "ok") && LIVE()) {
      for (pass in seq_len(RANK_TRIES)) {
        miss <- RP[RP$status != "ok", , drop = FALSE]
        if (!nrow(miss) || STOP || !LIVE()) break
        if (pass == 1) {
          cat(sprintf("\n[1단계] 순위표 수집: %d개 시장 · %d페이지%s\n", length(unique(miss$code)), nrow(miss),
                      if (any(RP$status == "ok")) " (이미 받은 페이지는 그대로 두고 빠진 것만)" else ""))
        } else {
          wake <- Sys.time() + COOLDOWN_MIN * 60
          if (!TEST_MODE && kst_today() + as.numeric(kst_date_of(wake) - kst_date_of(Sys.time())) != BASE) {
            cat(sprintf("\n[1단계] 빠진 페이지가 남았지만, %g분 쉬고 나면 기준일(목)이 지나므로 다시 시도하지 않습니다.\n", COOLDOWN_MIN))
            break
          }
          cat(sprintf("\n[1단계] 빠진 %d개 시장 · %d페이지 → %g분 쉬고 다시 시도 (%d/%d번째 순회, 재개 예정 %s)\n",
                      length(unique(miss$code)), nrow(miss), COOLDOWN_MIN, pass, RANK_TRIES, format(wake, "%H:%M")))
          Sys.sleep(COOLDOWN_MIN * 60)
          for (cd in unique(miss$code)) try(httr::handle_reset(base_of(TARGETS$list_url[TARGETS$code == cd])), silent = TRUE)
        }
        for (cd in unique(miss$code)) {                          # 막힌 시장은 기다리지 않고 다음 시장으로
          if (STOP || !LIVE()) break
          tg <- targets_rank[targets_rank$code == cd, ]
          COUNTRY_BLOCKED <- FALSE
          cat(sprintf("[목록] %s (%s)\n", tg$country, domain_of(tg$list_url)))
          for (pg in miss$page[miss$code == cd]) {
            if (!LIVE()) { cat("   기준일(목) 자정이 지나 순위표 수집을 멈춥니다.\n"); break }
            st <- rank_page(tg, pg)
            if (st == "blocked") { cat("   → 차단됨. 이 시장은 미루고 다음 시장으로 넘어갑니다.\n"); break }
            polite_sleep()
            if (STOP) break
          }
        }
      }
    } else if (any(RP$status != "ok")) {
      cat(sprintf("\n[1단계] 오늘은 기준일(%s, 목)이 아니어서 실시간 순위는 받지 않습니다.\n", format(BASE)))
    }
    if (!fixed && all(RP$status == "ok") && !STOP) {             # 모든 순위 확보 → 이 주의 기준 순위로 고정
      attr(lists, "rank_fixed_at") <- kst_now()
      fixed <- TRUE; CHANGED <- TRUE
      save_lists()
      cat(sprintf("\n[순위 고정] %d개 시장의 순위를 모두 확보 → 이 주의 기준 순위로 고정했습니다 (%s)\n",
                  length(unique(RP$code)), attr(lists, "rank_fixed_at")))
    }
    if (!fixed) report_missing()

    ## 2단계: 책 정보 (순위가 고정된 뒤에만, 받지 않은 책만 이어서) ------
    #  1바퀴: 나라 순서대로 받다가 막히면 기다리지 않고 다음 나라로
    #  2바퀴: 막혔던 나라가 있으면 80분 한 번 쉬고 그 나라들만 다시 (이때도 막히면 기다리지 않고 다음 나라로)
    #  그 뒤에도 막힌 나라만 남으면 저장하고 종료 → 다음에 다시 실행하면 이어서 받음
    if (DETAILS && fixed && !STOP) {
      pending <- targets_detail$code
      since_sync <- 0
      for (round in 1:2) {
      blocked_now <- character()
      for (cd in pending) {
        if (STOP) break
        tg <- targets_detail[targets_detail$code == cd, ]
        lst <- lists[[tg$code]]
        if (is.null(lst)) next
        lst <- head(filter(lst, rank <= TOP_N), TOP_N)
        keys <- paste(tg$code, lst$asin, sep = "_")
        done_n <- sum(vapply(keys, function(k) is_done(details[[k]]), logical(1)))
        if (done_n == nrow(lst)) next                     # 다 받은 나라는 건너뜀
        cat(sprintf("\n[상세] %s: %d/%d권 받음 → 이어서\n", tg$country, done_n, nrow(lst)))
        COUNTRY_BLOCKED <- FALSE
        fetched <- 0
        for (j in seq_len(nrow(lst))) {
          if (STOP || COUNTRY_BLOCKED) break
          asin <- lst$asin[j]; key <- keys[j]
          prev <- details[[key]]
          if (is_done(prev)) next
          tries <- if (is.null(prev) || is.null(prev$tries)) 0 else prev$tries

          t_fetch <- now_str()
          url <- product_url(tg, asin)
          res <- get_page(url, tg$currency)                              # 막히면 기다리지 않음
          if (!is.null(res) && res$status == 404 && isTRUE(tg$en)) {   # 영어 화면 미지원 → 현지어로
            url <- sub("/-/en/", "/", url, fixed = TRUE)
            res <- get_page(url, tg$currency)
          }
          if (is.null(res)) next
          parsed <- tryCatch(parse_product(res$doc), error = function(e) list(has_details = FALSE))
          rec <- c(list(code = tg$code, asin = asin, product_url = url, http_status = res$status,
                        tries = tries + 1, detail_fetched_at = t_fetch), parsed)
          if (!isTRUE(rec$has_details) && !is.null(prev) && !is.na(or_na(prev$title))) rec <- modifyList(prev, rec[!is.na(rec)])
          details[[key]] <- rec
          save_cache(details, DETAIL_LOCAL)                              # 내 컴퓨터 사본: 한 권마다
          fetched <- fetched + 1; since_sync <- since_sync + 1; CHANGED <- TRUE
          if (since_sync >= DRIVE_SYNC_EVERY) { sync_rds(DETAIL_NAME); since_sync <- 0 }   # 드라이브: DRIVE_SYNC_EVERY권마다
          note <- if (res$status == 404) "  (페이지 없음 404)" else if (isTRUE(rec$has_details)) "" else "  (상세 없음 → 다음 실행 때 재시도)"
          cat(sprintf("   [%3d] %s %s%s\n", lst$rank[j], asin, substr(as.character(rec$title), 1, 55), note))
          polite_sleep()
        }
        if (COUNTRY_BLOCKED) {
          blocked_now <- c(blocked_now, cd)
          cat(sprintf("   → 차단됨. %s 책 정보는 잠시 미루고 다음 나라부터 받습니다.\n", tg$country))
        }
        if (since_sync > 0) { sync_rds(DETAIL_NAME); since_sync <- 0 }   # 나라 하나를 마칠 때마다 드라이브에도 저장
      }
      if (!length(blocked_now) || STOP) break
      nm <- paste(targets_detail$country[match(blocked_now, targets_detail$code)], collapse = ", ")
      if (round == 1) {
        cat(sprintf("\n[2단계] 책 정보가 막힌 %d개국(%s) → %g분 쉬고 한 번 더 시도 (재개 예정 %s)\n",
                    length(blocked_now), nm, COOLDOWN_MIN, format(Sys.time() + COOLDOWN_MIN * 60, "%H:%M")))
        Sys.sleep(COOLDOWN_MIN * 60)
        for (cd in blocked_now) try(httr::handle_reset(base_of(TARGETS$list_url[TARGETS$code == cd])), silent = TRUE)
        pending <- blocked_now
      } else {
        DETAIL_BLOCKED <- blocked_now
        cat(sprintf("\n[2단계] 80분 뒤에도 막힌 나라만 남았습니다(%s) → 지금까지 받은 것을 저장하고 끝냅니다.\n", nm))
      }
      }
    }
  }, interrupt = function(e) {
    interrupted <<- TRUE
  }, error = function(e) {
    err_msg <<- conditionMessage(e)
  })
}

# 10. 마무리 저장 -----------------------------------------------
if (RUN) {
  if (interrupted) cat("\n멈춤(Esc) → 지금까지 받은 것을 저장합니다.\n")
  if (!is.null(err_msg)) cat("\n오류로 멈춤:", err_msg, "\n→ 지금까지 받은 것을 저장합니다.\n")
  cat("\n[저장]\n")
  if (!is.null(lp) || length(lists) || any(RP$attempts > 0)) save_lists()            # 받은 것이 하나도 없으면 빈 RDS를 만들지 않음
  if (!is.null(dp) || length(details)) { save_cache(details, DETAIL_LOCAL); sync_rds(DETAIL_NAME) }

  fixed <- !is.null(attr(lists, "rank_fixed_at"))
  missing_rank <- sum(RP$status != "ok")
  left <- sum(vapply(seq_len(nrow(targets_detail)), function(i) {
    lst <- lists[[targets_detail$code[i]]]
    if (is.null(lst)) return(0L)
    lst <- head(filter(lst, rank <= TOP_N), TOP_N)
    sum(!vapply(paste(targets_detail$code[i], lst$asin, sep = "_"), function(k) is_done(details[[k]]), logical(1)))
  }, integer(1)))
  complete <- fixed && missing_rank == 0 && (left == 0 || !DETAILS)

  # 다 받았으면 이 주차 엑셀을 만들어 저장 (이미 저장돼 있고 이번에 바뀐 것이 없으면 그대로 둠)
  if (complete) {
    need <- CHANGED || TEST_MODE || is_pending(REL$amazon_raw, XLSX_NAME) ||
            is.null(tryCatch(remote_find(REL$amazon_raw, XLSX_NAME), error = function(e) NULL))
    if (need) save_week_excel() else cat(sprintf("   이 주차 엑셀은 이미 저장되어 있습니다: amazon/amazon_rawdata/%s\n", XLSX_NAME))
  }
  update_amazon_panel()             # 주차 엑셀을 누적 패널에 반영 (전에 패널만 실패했으면 복구)
  drive_ok <- drive_report()

  if (complete && drive_ok) {
    cat(sprintf("\n기준일 %s 주차 수집 완료. %s\n", format(BASE),
                if (bd$auto) sprintf("다음 주차는 %s(목)에 이 파일을 그대로 실행하면 시작합니다.", format(BASE + 7))
                else if (TEST_MODE) "(시험 실행)"
                else "BASE_DATE를 \"auto\"로 되돌려 두세요 → 다음 목요일에 새 주차가 시작됩니다."))
  } else if (complete) {
    cat("\n수집은 끝났지만 구글 드라이브 저장에 실패한 파일이 있어 '완료'로 표시하지 않습니다 (위 안내 참고).\n")
  } else if (!fixed) {
    cat(sprintf("\n남은 것: 순위표 %d페이지 → 위 [순위 누락] 안내를 따라 주세요 (순위가 모두 모이기 전에는 책 정보를 받지 않습니다).\n",
                missing_rank))
  } else {
    until <- BASE + NEW_WAVE_DAYS - 1
    cat(sprintf("\n남은 것: 책 정보 %d권 → %s\n", left,
                if (bd$auto) sprintf("%s(%s)까지 이 파일을 그대로 다시 실행하면 이어서 받습니다 (그 뒤에는 BASE_DATE <- \"%s\").",
                                     format(until), wday_ko(until), format(BASE))
                else "이 파일을 그대로 다시 실행하면 이어서 받습니다."))
    if (STOP) cat("(실행을 멈췄습니다 → 위 안내를 확인한 뒤 다시 실행하세요)\n")
    if (length(DETAIL_BLOCKED))
      cat(sprintf("(책 정보가 막혀 남은 나라: %s → 몇 시간 뒤나 다음 날 다시 실행하세요)\n",
                  paste(TARGETS$country[match(DETAIL_BLOCKED, TARGETS$code)], collapse = ", ")))
  }
}
})
