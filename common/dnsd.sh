#!/system/bin/sh
# 独立观察进程：抓 DNS 查询并落库（Android 的 awk 没有 systime，改由 shell 打时间戳）
CSV="$1"
[ -z "$CSV" ] && exit 1
mkdir -p "${CSV%/*}" 2>/dev/null

/system/bin/tcpdump -i any -nn -l 'udp port 53' 2>/dev/null | while IFS= read -r line; do
  case "$line" in
    *" A? "*|*" AAAA? "*|*" HTTPS? "*)
      d=$(printf '%s\n' "$line" | sed -n 's/.* [A]*AA*? \([^ ]*\).*/\1/p' | head -1)
      [ -z "$d" ] && d=$(printf '%s\n' "$line" | sed -n 's/.* HTTPS? \([^ ]*\).*/\1/p' | head -1)
      [ -z "$d" ] && continue
      d=${d%.}
      case "$d" in *.*) ;; *) continue ;; esac
      case "$d" in *.arpa) continue ;; esac
      printf '%s,%s\n' "$(date +%s)" "$d" >> "$CSV"
      ;;
  esac
done
