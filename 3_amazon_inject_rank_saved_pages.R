# =============================================================
# 3번: 담당자가 저장한 아마존 순위표 HTML로 빠진 순위 보완 (구글 드라이브판)
#
#  2번이 [순위 누락]으로 알려 준 시장·페이지가 있을 때만 씁니다.
#  1) 2번이 알려 준 주소를 목요일 안에 크롬에서 열고 Ctrl+S → 파일 형식 '웹페이지, HTML만' → 저장
#     (페이지마다 파일 1개. 페이지 코드 안에 50개 순위와 상품 번호(ASIN)가 다 들어 있어 스크롤할 필요 없음)
#  2) 저장한 파일을 구글 드라이브 Comic_DB/amazon/check_missing_HTML/ 에 넣고 이 파일 실행
#     (2번이 실행 중이면 먼저 멈춘 뒤 실행하세요)
#  3) 끝나면 2번 코드를 다시 실행 → 순위가 다 모였는지 확인하고 고정한 뒤 책 정보 수집으로 이어갑니다
#
#  - 드라이브 check_missing_HTML 의 HTML을 모두 읽어, 기준일(그 주 목요일)에 저장된 파일만 씁니다
#    (파일의 저장·수정 날짜로 확인. 다른 날 저장된 파일은 건너뜀)
#  - 어느 시장인지는 파일 내용(페이지 주소)으로, 몇 페이지인지는 그 안의 순위(1~50위 / 51~100위)로 판단합니다
#  - 빠진 페이지의 순위를 넣습니다. 이미 확보한 페이지와 내용이 다르거나(그사이 순위가 바뀜),
#    같은 상품이 서로 다른 순위에 있으면 HTML을 기준으로 정리하고 그 내역을 '충돌'로 표시합니다
#  - 순위 확보 시각 = HTML 파일을 저장한 시각. 같은 HTML을 여러 번 넣어도 행이 중복되지 않습니다
#  - 결과는 드라이브 amazon/amazon_rds/amz_lists_YYYYMMDD.rds 에 저장합니다
#  - 이 주의 순위가 이미 고정된 뒤(2번이 책 정보 수집을 시작한 뒤)에는 순위를 바꾸지 않습니다
# =============================================================
pkgs <- c("rvest", "xml2", "stringr", "dplyr", "jsonlite", "googledrive", "httpuv")
new  <- pkgs[!pkgs %in% rownames(installed.packages())]
if (length(new)) install.packages(new)
suppressPackageStartupMessages({ library(rvest); library(stringr); library(dplyr) })

# ★ 구글 드라이브 (1·2·3번 코드 모두 같게)
DRIVE_FOLDER_ID  <- "1RxL4VohlpPH1H0zlUNqZpVZdvC4i0XoZ"   # 내 드라이브 / Comic_DB 폴더 (폴더 주소 끝의 ID)
GOOGLE_EMAIL     <- "msiskku.ai@gmail.com"   # Comic_DB 소유 계정. 이 계정으로 로그인합니다 (다른 계정을 쓰려면 여기만 바꾸기)
DRIVE_LOCAL_PATH <- NULL   # 보통 NULL. 구글 드라이브 데스크톱 앱 폴더로 쓰려면 그 안의 Comic_DB 경로. 예) "G:/내 드라이브/Comic_DB"
# 내 컴퓨터 사본·오류 기록을 두는 곳  (윈도우: C:/Users/사용자/Comic_DB_local)
LOCAL_DIR        <- file.path(if (nzchar(Sys.getenv("USERPROFILE"))) Sys.getenv("USERPROFILE") else path.expand("~"), "Comic_DB_local")

# ★ 기준일 = 한국시간 목요일 (2번과 같게)
#   "auto": 목요일에 실행하면 그날, 금~월요일에 실행하면 지난 목요일 주차에 넣습니다.
#   날짜를 직접 쓰면 그 목요일 주차에 넣음: 예) BASE_DATE <- "2026-12-10"
BASE_DATE     <- "auto"
NEW_WAVE_DAYS <- 5
ALLOW_FILE_DATE_MISMATCH <- FALSE   # TRUE면 저장 날짜가 기준일과 다른 HTML도 넣음 (목요일에 저장했는데 날짜가 바뀌어 보일 때만)

# 메인 크롤러와 같은 나라 목록 (어느 나라 페이지인지 알아보는 데 씀)
TARGETS <- tibble::tribble(
  ~country,          ~code, ~list_url,
  "us",              "US",  "https://www.amazon.com/gp/bestsellers/books/4366",
  "캐나다",             "CA",  "https://www.amazon.ca/gp/bestsellers/books/13932641",
  "멕시코",             "MX",  "https://www.amazon.com.mx/gp/bestsellers/books/9570133011/ref=zg_bs_nav_books_1",
  "브라질",             "BR",  "https://www.amazon.com.br/gp/bestsellers/books/7842710011",
  "영국",              "GB",  "https://www.amazon.co.uk/gp/bestsellers/books/274081",
  "아일랜드",            "IE",  "https://www.amazon.ie/gp/bestsellers/books/94786409031",
  "독일",              "DE",  "https://www.amazon.de/gp/bestsellers/books/287621",
  "프랑스",             "FR",  "https://www.amazon.fr/gp/bestsellers/books/301133",
  "이탈리아",            "IT",  "https://www.amazon.it/gp/bestsellers/books/508784031",
  "스페인",             "ES",  "https://www.amazon.es/gp/bestsellers/books/902516031",
  "네덜란드",            "NL",  "https://www.amazon.nl/gp/bestsellers/books/16437522031",
  "벨기에",             "BE",  "https://www.amazon.com.be/-/en/gp/bestsellers/books/27882919031/ref=zg_bs_nav_books_1",
  "스웨덴",             "SE",  "https://www.amazon.se/gp/bestsellers/books/20686376031",
  "폴란드",             "PL",  "https://www.amazon.pl/gp/bestsellers/books/20788874031/ref=zg_bs_nav_books_1",
  "일본",              "JP",  "https://www.amazon.co.jp/-/en/gp/bestsellers/books/2501045051/ref=zg_bs_unv_books_2_2278488051_2",
  "인도",              "IN",  "https://www.amazon.in/gp/bestsellers/books/1318104031",
  "싱가포르",            "SG",  "https://www.amazon.sg/gp/bestsellers/books/6401273051/ref=zg_bs_nav_books_1",
  "호주",              "AU",  "https://www.amazon.com.au/gp/bestsellers/books/4893847051/ref=zg_bs_nav_books_1",
  "아랍에미리트",          "AE",  "https://www.amazon.ae/gp/bestsellers/books/12379685031/ref=zg_bs_nav_books_1",
  "사우디아라비아",         "SA",  "https://www.amazon.sa/-/en/gp/bestsellers/books/16964837031/ref=zg_bs_nav_books_1",
  "튀르키예",            "TR",  "https://www.amazon.com.tr/gp/bestsellers/books/13808228031/ref=zg_bs_nav_books_1",
  "이집트",             "EG",  "https://www.amazon.eg/-/en/gp/bestsellers/books/21826601031/ref=zg_bs_nav_books_1",
  "남아프리카공화국",        "ZA",  "https://www.amazon.co.za/gp/bestsellers/books/28015965031/ref=zg_bs_nav_books_1"
)

# 순위표 파싱 (메인 크롤러와 같은 함수)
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

domain_of <- function(url) str_match(url, "^https?://([^/]+)")[, 2]
node_of   <- function(url) str_match(url, "/bestsellers/books/(\\d+)")[, 2]
bare      <- function(d) sub("^www\\.", "", d)

# 이 html이 어느 나라 순위표인지: 페이지 주소(canonical 등) → 파일 이름 → 본문에 가장 많이 나온 아마존 주소 순으로 판단
which_country <- function(doc, raw, path) {
  u <- html_attr(html_element(doc, "link[rel='canonical']"), "href")
  if (is.na(u)) u <- html_attr(html_element(doc, "meta[property='og:url']"), "content")
  if (is.na(u)) u <- str_match(raw, "saved from url=\\(\\d+\\)(\\S+)")[, 2]
  if (!is.na(u)) {
    i <- match(bare(domain_of(u)), bare(domain_of(TARGETS$list_url)))
    if (!is.na(i)) {
      if (!is.na(node_of(u)) && node_of(u) != node_of(TARGETS$list_url[i]))
        return(list(code = NA, why = sprintf("%s의 다른 분류 페이지로 보여 넣지 않습니다 (%s)", TARGETS$country[i], u)))
      return(list(code = TARGETS$code[i], why = ""))
    }
  }
  fc <- toupper(str_extract(basename(path), "^[A-Za-z]{2}(?![A-Za-z])"))
  if (!is.na(fc) && fc %in% TARGETS$code) return(list(code = fc, why = ""))
  doms <- unique(domain_of(TARGETS$list_url))
  cnt  <- vapply(doms, function(d) str_count(raw, fixed(paste0(d, "/"))), numeric(1))
  o <- order(cnt, decreasing = TRUE)
  if (cnt[o[1]] > 0 && cnt[o[1]] >= 2 * cnt[o[2]])
    return(list(code = TARGETS$code[match(doms[o[1]], domain_of(TARGETS$list_url))], why = ""))
  list(code = NA, why = "어느 나라 페이지인지 알 수 없습니다 → 파일 이름을 IT_1.html처럼 나라 코드로 시작하게 바꿔 다시 실행하세요")
}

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

# ---- 실행 -------------------------------------------------------------
#  (오류나 Esc로 멈춰도 RStudio 디버거가 열리지 않도록 실행부 전체를 run_safely 로 감쌈)
run_safely({
bd <- resolve_base_date(BASE_DATE, NEW_WAVE_DAYS)
if (bd$expired)
  stop(sprintf(paste0("오늘은 지난 목요일(%s)로부터 %d일이 지나 자동으로 주차를 고르지 않습니다.\n",
                      "  그 주차에 넣으려면 BASE_DATE <- \"%s\" 로 지정해 실행하세요."),
               format(bd$date), NEW_WAVE_DAYS, format(bd$date)), call. = FALSE)
BASE <- bd$date
WAVE <- format(BASE, "%Y%m%d")
LIST_NAME <- paste0("amz_lists_", WAVE, ".rds")
drive_connect()
flush_pending(REL$amazon_rds)                                     # 지난번에 못 올린 사본이 있으면 먼저 올림
cat(sprintf("기준일 %s(%s) | 넣을 곳: 드라이브 amazon/amazon_rds/%s\n\n", format(BASE), wday_ko(BASE), LIST_NAME))

lp <- pull(REL$amazon_rds, LIST_NAME)
if (is.null(lp))
  stop(sprintf("드라이브 amazon/amazon_rds/ 에 기준일 %s의 순위 파일(%s)이 없습니다 → 2번 코드를 먼저 실행하세요.",
               format(BASE), LIST_NAME), call. = FALSE)
lists <- readRDS(lp)
if (!is.null(attr(lists, "rank_fixed_at")))
  stop(sprintf(paste0("이 주(%s)의 순위는 이미 모두 확보되어 %s에 기준 순위로 고정되었습니다 → HTML로 바꾸지 않습니다.\n",
                      "  2번 코드를 그대로 실행하면 책 정보 수집을 이어갑니다."), format(BASE), attr(lists, "rank_fixed_at")), call. = FALSE)
lists[] <- lapply(lists, with_page_cols)
RP <- rank_pages_of(lists, TARGETS)
conflicts <- attr(lists, "rank_conflicts") %||%
  data.frame(code = character(), page = integer(), rank = integer(), asin = character(), kept_rank = integer(),
             removed_source = character(), recorded_at = character(), stringsAsFactors = FALSE)
applied <- attr(lists, "html_applied") %||%
  data.frame(file = character(), md5 = character(), code = character(), page = integer(), saved_at = character(),
             result = character(), applied_at = character(), stringsAsFactors = FALSE)
n_conf0 <- nrow(conflicts); n_appl0 <- nrow(applied)
miss0 <- RP[RP$status != "ok", c("code", "page"), drop = FALSE]
cat(sprintf("지금 빠진 순위: %s\n\n", if (nrow(miss0)) paste(sprintf("%s %d페이지", miss0$code, miss0$page), collapse = ", ") else "없음"))

# 드라이브 check_missing_HTML 의 HTML 중 기준일에 저장된 것만
files <- remote_ls(REL$amazon_html)
files <- files[!files$folder & grepl("\\.html?$", files$name, ignore.case = TRUE), , drop = FALSE]
if (!nrow(files))
  stop("드라이브 Comic_DB/amazon/check_missing_HTML/ 에 HTML 파일(.html / .htm)이 없습니다.", call. = FALSE)
files <- files[order(files$modified), , drop = FALSE]
files$day <- kst_date_of(files$modified)
other <- files[files$day != BASE, , drop = FALSE]
if (nrow(other)) {
  cat(sprintf("기준일(%s)이 아닌 날 저장된 HTML %d개 → %s\n", format(BASE), nrow(other),
              if (ALLOW_FILE_DATE_MISMATCH) "ALLOW_FILE_DATE_MISMATCH = TRUE 라서 함께 씁니다" else "건너뜁니다"))
  for (i in seq_len(min(nrow(other), 10)))
    cat(sprintf("   - %s (저장 %s)\n", other$name[i], format(other$modified[i], "%Y-%m-%d %H:%M", tz = KST)))
  if (nrow(other) > 10) cat(sprintf("   ... 외 %d개\n", nrow(other) - 10))
  if (!ALLOW_FILE_DATE_MISMATCH) files <- files[files$day == BASE, , drop = FALSE]
  cat("\n")
}
if (!nrow(files))
  stop(sprintf("기준일(%s)에 저장된 HTML이 없습니다. 목요일에 저장한 파일을 넣었는지 확인하세요.", format(BASE)), call. = FALSE)

# 파일마다: 어느 시장·몇 페이지인지 확인하고 순위 뽑기
dl_dir <- file.path(LOCAL_DIR, REL$amazon_html, WAVE)
dir.create(dl_dir, recursive = TRUE, showWarnings = FALSE)
found <- list()
for (i in seq_len(nrow(files))) {
  nm <- files$name[i]
  p  <- file.path(dl_dir, sprintf("%02d_%s", i, gsub("[^A-Za-z0-9._ -]", "_", nm)))
  got <- tryCatch({ remote_download(files$id[i], p); TRUE },
                  error = function(e) { cat(sprintf("%s: 내려받지 못했습니다 (%s)\n", nm, conditionMessage(e))); FALSE })
  if (!got) next
  raw <- paste(readLines(p, encoding = "UTF-8", warn = FALSE), collapse = "\n")
  doc <- tryCatch(read_html(raw), error = function(e) NULL)
  if (is.null(doc)) { cat(sprintf("%s: HTML로 읽을 수 없습니다\n", nm)); next }
  wc <- which_country(doc, raw, nm)
  if (is.na(wc$code)) { cat(sprintf("%s: %s\n", nm, wc$why)); next }
  df <- parse_list_page(doc)
  df <- df[!is.na(df$rank), , drop = FALSE]
  if (!nrow(df)) { cat(sprintf("%s: 순위 정보를 찾지 못했습니다 (보안문자 화면이 저장된 건 아닌지 확인)\n", nm)); next }
  saved <- format(files$modified[i], "%Y-%m-%d %H:%M:%S", tz = KST)
  for (pg in sort(unique(page_of(df$rank)))) {
    d <- df[page_of(df$rank) == pg, , drop = FALSE]
    if (!pg %in% 1:2) { cat(sprintf("%s: %d~%d위는 수집 범위(1~100위)가 아니어서 넣지 않습니다\n", nm, min(d$rank), max(d$rank))); next }
    cat(sprintf("%s → %s(%s) %s %d개 (저장 %s)\n", nm, TARGETS$country[TARGETS$code == wc$code], wc$code,
                page_label(pg), nrow(d), saved))
    found[[length(found) + 1]] <- list(code = wc$code, page = pg, df = d, saved = saved, file = nm, md5 = files$md5[i])
  }
}
if (!length(found)) stop("넣을 수 있는 순위를 찾지 못했습니다.", call. = FALSE)

# 같은 시장·페이지의 HTML이 여러 개면 가장 나중에 저장한 것을 씀
fkey <- vapply(found, function(f) paste(f$code, f$page), "")
use <- list()
for (k in unique(fkey)) {
  fs <- found[fkey == k]
  latest <- fs[[which.max(vapply(fs, function(f) as.numeric(as.POSIXct(f$saved, tz = KST)), 0))]]
  if (length(fs) > 1)
    cat(sprintf("※ %s %d페이지 HTML이 %d개 → 가장 나중에 저장한 %s 를 씁니다\n", latest$code, latest$page, length(fs), latest$file))
  use[[k]] <- latest
}

# 시장별로 넣기
#  - 빠진 페이지 → HTML 순위를 넣음
#  - 이미 확보한 페이지 → HTML과 같으면 그대로, 다르면(그사이 순위가 바뀜) HTML 기준으로 바꿈
#  - 같은 상품이 두 순위에 있으면 HTML(나중에 저장한 것) 쪽을 남기고 다른 쪽은 빼서 '충돌'로 기록
now <- kst_now()
n_add <- 0L; n_rep <- 0L; changed_any <- FALSE; new_conf <- 0L
sig <- function(d) sort(paste(d$list_page, d$rank, d$asin, d$rank_source, d$page_collected_at))
for (cd in unique(vapply(use, `[[`, "", "code"))) {
  hp <- Filter(function(u) u$code == cd, use)
  names(hp) <- vapply(hp, function(u) as.character(u$page), "")
  old <- with_page_cols(lists[[cd]])
  if (is.null(old))
    old <- tibble::tibble(asin = character(), rank = integer(), list_page = integer(),
                          page_collected_at = character(), rank_source = character())
  parts <- list(); how <- c()
  for (pg in 1:2) {
    o <- old[old$list_page == pg, , drop = FALSE]
    h <- hp[[as.character(pg)]]
    if (is.null(h)) { parts[[pg]] <- o; next }
    if (nrow(o) && setequal(paste(o$rank, o$asin), paste(h$df$rank, h$df$asin))) {
      parts[[pg]] <- o; how[as.character(pg)] <- "같음"; next
    }
    hd <- h$df; hd$list_page <- pg; hd$page_collected_at <- h$saved; hd$rank_source <- "html"
    parts[[pg]] <- hd; how[as.character(pg)] <- if (nrow(o)) "교체" else "추가"
  }
  all <- bind_rows(parts)
  tnum <- suppressWarnings(as.numeric(as.POSIXct(all$page_collected_at, tz = KST)))
  all <- all[order(all$rank_source != "html", -tnum, all$rank, na.last = TRUE), , drop = FALSE]
  dup <- duplicated(all$asin)
  if (any(dup)) {
    rm <- all[dup, , drop = FALSE]
    rec <- data.frame(code = cd, page = as.integer(rm$list_page), rank = as.integer(rm$rank), asin = rm$asin,
                      kept_rank = as.integer(all$rank[match(rm$asin, all$asin)]), removed_source = rm$rank_source,
                      recorded_at = now, stringsAsFactors = FALSE)
    k_old <- paste(conflicts$code, conflicts$page, conflicts$rank, conflicts$asin)
    new_conf <- new_conf + sum(!(paste(rec$code, rec$page, rec$rank, rec$asin) %in% k_old))
    conflicts <- bind_rows(conflicts, rec)
    conflicts <- conflicts[!duplicated(paste(conflicts$code, conflicts$page, conflicts$rank, conflicts$asin)), , drop = FALSE]
  }
  new <- all[!dup, , drop = FALSE] |> arrange(rank)
  nm <- TARGETS$country[TARGETS$code == cd]
  if (!identical(sig(old), sig(new))) {
    a <- sum(!(new$rank %in% old$rank))
    r <- sum(new$rank %in% old$rank & !(paste(new$rank, new$asin) %in% paste(old$rank, old$asin)))
    n_add <- n_add + a; n_rep <- n_rep + r; changed_any <- TRUE
    lists[[cd]] <- finish_country(new)
    cat(sprintf("%s(%s): %s → 순위 %d개 추가%s%s\n", nm, cd,
                paste(sprintf("%s페이지 %s", names(how), how), collapse = ", "), a,
                if (r) sprintf(", %d개는 HTML 기준으로 바뀜", r) else "",
                if (any(dup)) sprintf(", 같은 상품이 두 순위에 있어 %d개 정리", sum(dup)) else ""))
  } else {
    cat(sprintf("%s(%s): 이미 들어 있는 내용과 같습니다 → 바꾸지 않음\n", nm, cd))
  }
  for (pg in names(hp)) {                                   # 시장·페이지 상태 갱신
    i <- which(RP$code == cd & RP$page == as.integer(pg))
    rows <- lists[[cd]][lists[[cd]]$list_page == as.integer(pg), , drop = FALSE]
    if (!nrow(rows)) next
    if (how[pg] != "같음" || RP$status[i] != "ok") {
      RP$status[i] <- "ok"; RP$source[i] <- rows$rank_source[1]
      RP$collected_at[i] <- rows$page_collected_at[1]; RP$last_error[i] <- NA_character_
    }
    applied <- bind_rows(applied, data.frame(file = hp[[pg]]$file, md5 = hp[[pg]]$md5, code = cd, page = as.integer(pg),
                                             saved_at = hp[[pg]]$saved, result = unname(how[pg]), applied_at = now,
                                             stringsAsFactors = FALSE))
  }
}
applied <- applied[!duplicated(paste(applied$md5, applied$code, applied$page)), , drop = FALSE]

# 저장: 내 컴퓨터 사본 → 드라이브 (같은 목요일 이름의 RDS를 갱신)
saved_ok <- TRUE
if (changed_any || nrow(conflicts) != n_conf0 || nrow(applied) != n_appl0) {
  obj <- lists
  attr(obj, "rank_pages") <- RP
  attr(obj, "base_date") <- WAVE
  attr(obj, "rank_conflicts") <- conflicts
  attr(obj, "html_applied") <- applied
  tmp <- paste0(lp, ".tmp")
  saveRDS(obj, tmp)
  if (!file.rename(tmp, lp)) { file.copy(tmp, lp, overwrite = TRUE); unlink(tmp) }
  saved_ok <- push(REL$amazon_rds, LIST_NAME, guard = TRUE)
}

# 결과 표시
cat(sprintf("\n[보완 결과] 기준일 %s\n  추가한 순위 %d개 · HTML 기준으로 바뀐 순위 %d개 · 새로 기록한 충돌 %d개\n",
            format(BASE), n_add, n_rep, new_conf))
m <- RP[RP$status != "ok", , drop = FALSE]
if (nrow(m)) {
  cat(sprintf("  남은 누락: %d개 시장 · %d페이지\n", length(unique(m$code)), nrow(m)))
  for (i in seq_len(nrow(m)))
    cat(sprintf("   - %s(%s) %s\n       %s\n", TARGETS$country[TARGETS$code == m$code[i]], m$code[i], page_label(m$page[i]), m$url[i]))
} else cat("  남은 누락: 없음 (모든 시장·페이지의 순위가 있습니다)\n")
hole <- conflicts[!vapply(seq_len(nrow(conflicts)), function(i) {
  t <- lists[[conflicts$code[i]]]; !is.null(t) && conflicts$rank[i] %in% t$rank }, logical(1)), , drop = FALSE]
if (nrow(hole)) {
  cat(sprintf("  남은 충돌: 같은 상품이 두 순위에 있어 빼 둔 순위 %d개 (그 순위는 비어 있음)\n", nrow(hole)))
  for (i in seq_len(nrow(hole)))
    cat(sprintf("   - %s %d위 %s → %d위에 남김 (기록 %s)\n", hole$code[i], hole$rank[i], hole$asin[i], hole$kept_rank[i], hole$recorded_at[i]))
  cat("    (그 페이지를 다시 저장해 넣으면 채워질 수 있습니다. 그대로 두어도 2번은 진행됩니다)\n")
} else cat("  남은 충돌: 없음\n")

drive_ok <- drive_report()
if (!saved_ok || !drive_ok) {
  cat("\n※ 보완 결과를 구글 드라이브에 저장하지 못했습니다 → '완료'가 아닙니다. 위 안내대로 다시 실행하세요.\n")
} else if (!nrow(m)) {
  cat("\n다음: 2번 코드를 다시 실행하세요 → 순위를 확인해 이 주의 기준 순위로 고정하고 책 정보 수집으로 이어갑니다.\n")
} else {
  cat("\n다음: 남은 페이지도 HTML로 저장해 check_missing_HTML 에 넣고 이 3번을 다시 실행하거나,\n",
      "     오늘(목) 안이면 2번을 다시 실행해 빠진 페이지를 다시 시도하세요.\n")
}
})
