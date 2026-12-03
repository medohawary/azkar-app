#!/bin/bash
# كام مرة اتحمّل التطبيق
T=$(printf "protocol=https\nhost=github.com\n\n" | git credential fill 2>/dev/null | sed -n 's/^password=//p')
curl -s "https://api.github.com/repos/medohawary/azkar-app/releases" -H "Authorization: Bearer $T" | node -e '
let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{
 const rs=JSON.parse(s); let total=0;
 rs.forEach(r=>r.assets.forEach(a=>{ total+=a.download_count; console.log(r.tag_name, a.name, "→", a.download_count); }));
 console.log("الإجمالي:", total);
});'
