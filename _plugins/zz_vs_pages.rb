# frozen_string_literal: true
# 우아프랜차이즈: 같은 업종 브랜드 두 곳 창업비용·매출 비교 페이지 (/vs/)
# 업종마다 가맹점이 많은 브랜드끼리 짝을 짓는다. 주소는 브랜드 이름 기반이라 데이터가 갱신돼도 유지된다.
# _data/vs_pairs.json 에 적힌 짝은 순위가 바뀌어도 계속 만든다(VS_SAVE=1 빌드로 갱신).
require 'json'
require_relative 'hub_common'
require_relative 'brand_generator'
require_relative 'tax_links'

module WooaVs
  TOP = 20
  TOP_BY = { '커피' => 30, '치킨' => 30, '피자' => 30 }.freeze
  MIN_STORES = 10
  SKIP = /\A(기타|임대|운송|인력 파견|종합소매점|유아)/.freeze # 서로 다른 업종이 섞여 있어 비교가 성립하지 않음
  ALIAS = {
    '비에이치씨(BHC)' => 'BHC',
    '메가엠지씨커피(MEGA MGC COFFEE)' => '메가커피',
    '씨유(CU)' => 'CU',
    '지에스25(GS25)' => 'GS25',
    '던킨/던킨도너츠' => '던킨도너츠',
    '불닭발땡초동대문엽기떡볶이' => '동대문엽기떡볶이'
  }.freeze

  def self.short(name)
    return ALIAS[name] if ALIAS[name]

    s = name.to_s.sub(/\s*\([^()]*\)\s*\z/, '').strip
    s.empty? ? name.to_s.strip : s
  end

  def self.josa(word, with, without)
    ch = word.to_s[/[가-힣A-Za-z0-9](?=[^가-힣A-Za-z0-9]*\z)/].to_s
    batchim = case ch
              when /[가-힣]/ then ((ch.ord - 0xAC00) % 28) != 0
              when /[013678LMNRlmnr]/ then true
              else false
              end
    "#{word}#{batchim ? with : without}"
  end

  def self.mid(str)
    Jekyll::FrcStats.mid(str)
  end

  def self.money(str)
    v = mid(str)
    v && v.positive? ? v : nil
  end

  def self.fmt(v)
    v ? Jekyll::FrcStats.fmt(v) : '-'
  end

  class Generator < Jekyll::Generator
    safe true
    priority :lowest

    def generate(site)
      @site = site
      all = (site.data['brand_all'] || []).reject { |b| b['slug'].to_s.empty? || b['brandNm'].to_s.empty? }
      return if all.empty?

      @year = data_year
      @made = 0
      @links = Hash.new { |h, k| h[k] = [] } # brand slug => 비교 링크
      saved = load_saved
      index = []

      all.group_by { |b| [b['lclas'].to_s, b['mlsfc'].to_s] }.sort.each do |(lclas, mlsfc), list|
        next if mlsfc.empty? || mlsfc =~ SKIP

        res = category(lclas, mlsfc, list, saved)
        index << res if res
      end
      return if index.empty?

      main_index(index)
      attach(index)
      save(index) if ENV['VS_SAVE'] == '1'
      Jekyll.logger.info 'VsGenerator:', "브랜드 비교 페이지 #{@made}개"
    end

    private

    def data_year
      path = File.join(@site.source, '_rawdata/brand_stats_raw.json')
      return nil unless File.exist?(path)

      JSON.parse(File.read(path, encoding: 'utf-8')).map { |r| r['yr'].to_s }.reject(&:empty?).max
    end

    def saved_path
      File.join(@site.source, '_data/vs_pairs.json')
    end

    def load_saved
      return {} unless File.exist?(saved_path)

      JSON.parse(File.read(saved_path, encoding: 'utf-8'))
    end

    def save(index)
      File.write(saved_path, JSON.generate(index.to_h { |c| [c[:gslug], c[:pairs].map { |a, b| [a[:key], b[:key]] }] }), encoding: 'utf-8')
    end

    def entry(b)
      short = WooaVs.short(b['brandNm'])
      { b: b, name: short, key: WooaHub.slugify(short), stores: b['frcsCnt'].to_i,
        cost: WooaVs.money(b['smtnAmt']), sales: WooaVs.money(b['avrgSls']) }
    end

    def category(lclas, mlsfc, list, saved)
      gslug = WooaHub.slugify("#{lclas}-#{mlsfc}")
      usable = list.map { |b| entry(b) }.select { |e| e[:cost] && e[:sales] && !e[:key].empty? }
      usable = usable.sort_by { |e| [-e[:stores], e[:b]['brandNm']] }.uniq { |e| e[:key] }
      top = usable.select { |e| e[:stores] >= MIN_STORES }.first(TOP_BY[mlsfc] || TOP)

      by_key = usable.to_h { |e| [e[:key], e] }
      pairs = {}
      top.combination(2).each { |x, y| add_pair(pairs, x, y) }
      Array(saved[gslug]).each do |ka, kb|
        add_pair(pairs, by_key[ka], by_key[kb]) if by_key[ka] && by_key[kb]
      end
      return nil if pairs.empty?

      ctx = {
        lclas: lclas, mlsfc: mlsfc, gslug: gslug,
        costs: usable.map { |e| e[:cost] }.sort,
        sales: usable.map { |e| e[:sales] }.sort_by { |v| -v },
        partners: Hash.new { |h, k| h[k] = [] }
      }
      pairs.each_value do |a, b|
        url = "/vs/#{gslug}/#{a[:key]}-vs-#{b[:key]}/"
        ctx[:partners][a[:key]] << [b, url]
        ctx[:partners][b[:key]] << [a, url]
      end
      ctx[:partners].each_value { |v| v.sort_by! { |o, _| [-o[:stores], o[:name]] } }
      pairs.each_value { |a, b| pair_page(ctx, a, b) }
      shown = ctx[:partners].keys.map { |k| by_key[k] }.sort_by { |e| [-e[:stores], e[:name]] }
      shown.each do |e|
        @links[e[:b]['slug']] = ctx[:partners][e[:key]].first(12).map { |o, url| { 'name' => "#{e[:name]} vs #{o[:name]}", 'url' => url } }
      end
      category_page(ctx, shown, pairs.size)
      { lclas: lclas, mlsfc: mlsfc, gslug: gslug, pairs: pairs.values, brands: shown }
    end

    # 이름 순으로 고정해야 가맹점 수가 바뀌어도 주소가 같다
    def add_pair(pairs, x, y)
      a, b = [x, y].sort_by { |e| e[:key] }
      pairs[[a[:key], b[:key]]] ||= [a, b]
    end

    def add(dir, title, desc, body)
      @site.pages << WooaHub::Page.new(@site, dir, title, desc[0, 155], body)
      @made += 1
    end

    def crumb(*parts)
      s = +%(<nav class="breadcrumb"><a href="/">홈</a>)
      parts.each do |text, url|
        s << '<span>›</span>'
        s << (url ? %(<a href="#{WooaHub.h(url)}">#{WooaHub.h(text)}</a>) : %(<span>#{WooaHub.h(text)}</span>))
      end
      s << '</nav>'
    end

    def section(title, inner)
      %(<div class="hub-section"><h2>#{WooaHub.h(title)}</h2>#{inner}</div>)
    end

    def source_note
      y = @year ? "#{@year}년 기준 " : ''
      %(<p class="hub-note">공정거래위원회 #{y}가맹사업 정보공개서 공공데이터입니다. 비용 항목은 구간으로 공개되며, 본문의 '약' 금액은 구간의 중간값입니다. 계약 전에 최신 정보공개서를 반드시 확인하세요.</p>)
    end

    def date_text(s)
      s.to_s =~ /\A(\d{4})(\d{2})\d{2}\z/ ? "#{Regexp.last_match(1)}년 #{Regexp.last_match(2).to_i}월" : '-'
    end

    def count_text(v)
      v.to_s.empty? ? '-' : "#{WooaHub.comma(v.to_i)}개"
    end

    def pair_table(a, b)
      x = a[:b]
      y = b[:b]
      rows = [
        ['가맹비', x['jngAmt'], y['jngAmt']],
        ['교육비', x['eduAmt'], y['eduAmt']],
        ['보증금', x['assrncAmt'], y['assrncAmt']],
        ['기타비용', x['etcAmt'], y['etcAmt']],
        ['창업비용 합계', x['smtnAmt'], y['smtnAmt']],
        ['연 평균매출', WooaVs.fmt(a[:sales]), WooaVs.fmt(b[:sales])],
        ['면적당 평균매출', WooaVs.fmt(WooaVs.money(x['arUnitAvrgSls'])), WooaVs.fmt(WooaVs.money(y['arUnitAvrgSls']))],
        ['가맹점 수', count_text(x['frcsCnt']), count_text(y['frcsCnt'])],
        ['신규 개점', count_text(x['newFrcsCnt']), count_text(y['newFrcsCnt'])],
        ['계약 종료', count_text(x['ctrtEndCnt']), count_text(y['ctrtEndCnt'])],
        ['가맹사업 시작', date_text(x['bizStrtDate']), date_text(y['bizStrtDate'])],
        ['가맹본부', x['corpNm'], y['corpNm']]
      ]
      s = +%(<div class="hub-table-wrap"><table class="hub-table is-pair"><thead><tr><th>항목</th>)
      [a, b].each { |e| s << %(<th><a href="/brand/#{WooaHub.h(e[:b]['slug'])}/">#{WooaHub.h(e[:name])}</a></th>) }
      s << '</tr></thead><tbody>'
      rows.each do |label, l, r|
        s << %(<tr><td>#{WooaHub.h(label)}</td><td>#{WooaHub.h(l.to_s.empty? ? '-' : l)}</td><td>#{WooaHub.h(r.to_s.empty? ? '-' : r)}</td></tr>)
      end
      s << '</tbody></table></div>'
    end

    # 두 값 비교 문장: 큰 쪽/작은 쪽을 말한다
    def compare_line(a, b, va, vb, label, less_word, more_word, pick)
      diff = (va - vb).abs
      return "#{label}은 두 브랜드가 비슷합니다(#{WooaVs.fmt(va)} · #{WooaVs.fmt(vb)})." if diff < [va, vb].max * 0.03

      first = (pick == :low ? va < vb : va > vb) ? [a, va, b, vb] : [b, vb, a, va]
      word = pick == :low ? less_word : more_word
      "#{label}은 #{WooaVs.josa(first[0][:name], '이', '가')} 약 #{WooaVs.fmt(first[1])}으로, #{first[2][:name]}(약 #{WooaVs.fmt(first[3])})보다 약 #{WooaVs.fmt(diff)} #{word}."
    end

    def pair_page(ctx, a, b)
      mlsfc = ctx[:mlsfc]
      title = "#{a[:name]} vs #{b[:name]} 창업비용 비교"
      cost_line = compare_line(a, b, a[:cost], b[:cost], '총 창업비용', '적습니다', '많습니다', :low)
      sales_line = compare_line(a, b, a[:sales], b[:sales], '연 평균매출', '적습니다', '많습니다', :high)
      store_line = "가맹점 수는 #{a[:name]} #{WooaHub.comma(a[:stores])}개, #{b[:name]} #{WooaHub.comma(b[:stores])}개입니다."

      body = +crumb(['브랜드 비교', '/vs/'], [mlsfc, "/vs/#{ctx[:gslug]}/"], ["#{a[:name]} vs #{b[:name]}", nil])
      body << %(<div class="hub-header"><h1>#{WooaHub.h(title)}</h1><p>#{WooaHub.h("#{ctx[:lclas]} · #{mlsfc} · 가맹비·매출·가맹점 수")}</p></div>)
      body << %(<p class="hub-lead">#{WooaHub.h([cost_line, sales_line, store_line].join(' '))}</p>)
      body << WooaHub::AD
      body << section('항목별 비교', pair_table(a, b))

      facts = [a, b].map { |e| position(ctx, e) }
      body << section("#{mlsfc} 업종 안에서의 위치", %(<ul class="hub-facts">#{facts.map { |f| "<li>#{WooaHub.h(f)}</li>" }.join}</ul>))

      loans = [a, b].filter_map do |e|
        l = Jekyll::TaxLinks.loan_half(e[:cost] * 10_000)
        %(<li><a href="#{WooaHub.h(l['url'])}">#{WooaHub.h("#{e[:name]} 창업비용의 절반(#{l['label']})을 빌릴 때 월 상환액")}</a></li>) if l
      end
      cost_help = '<p class="hub-lead">공시 창업비용에는 보통 점포 임차 보증금·권리금이 빠져 있고, 면적에 따라 인테리어비가 달라집니다. 자금 계획은 임차 비용과 몇 달치 운영비까지 더해 세우세요.</p>'
      cost_help += %(<ul class="hub-facts">#{loans.join}</ul>) unless loans.empty?
      body << section('실제로 필요한 자금', cost_help)

      [a, b].each do |e|
        others = ctx[:partners][e[:key]].reject { |o, _| o[:key] == a[:key] || o[:key] == b[:key] }.first(8)
        next if others.empty?

        body << section("#{e[:name]} 다른 비교", WooaHub.chips(others.map { |o, url| ["vs #{o[:name]}", "#{WooaHub.comma(o[:stores])}개점", url] }))
      end

      ratio = [a, b].map { |e| "#{e[:name]} 약 #{(e[:sales] / e[:cost]).round(1)}배" }.join(', ')
      body << WooaHub.faq([
        ["#{WooaVs.josa(a[:name], '과', '와')} #{b[:name]} 중 창업비용이 적은 곳은?", cost_line],
        ['창업비용 대비 매출은 어느 정도인가요?', "연 평균매출을 총 창업비용으로 나눈 값은 #{ratio}입니다. 매출은 이익이 아니므로 임대료·인건비·재료비·로열티를 뺀 금액으로 따져야 합니다."],
        ['평균매출만큼 벌 수 있나요?', '평균매출은 기존 가맹점 전체의 평균이라 상권과 면적에 따라 크게 다릅니다. 계약 전에 인근 가맹점주에게 직접 확인하는 것이 좋습니다.']
      ])
      body << source_note

      add("vs/#{ctx[:gslug]}/#{a[:key]}-vs-#{b[:key]}", "#{title} - 가맹비·평균매출·가맹점 수",
          "#{a[:name]} 창업비용 약 #{WooaVs.fmt(a[:cost])}, #{b[:name]} 약 #{WooaVs.fmt(b[:cost])}. 가맹비·교육비·보증금, 연 평균매출, 가맹점 수를 한 표로 비교.", body)
    end

    def position(ctx, e)
      cost_rank = ctx[:costs].count { |v| v < e[:cost] } + 1
      sales_rank = ctx[:sales].count { |v| v > e[:sales] } + 1
      "#{e[:name]}: 비용·매출을 공개한 #{ctx[:mlsfc]} 브랜드 #{WooaHub.comma(ctx[:costs].size)}곳 중 창업비용은 낮은 순 #{WooaHub.comma(cost_rank)}위, 연 평균매출은 높은 순 #{WooaHub.comma(sales_rank)}위"
    end

    def category_page(ctx, brands, pair_count)
      mlsfc = ctx[:mlsfc]
      title = "#{mlsfc} 프랜차이즈 브랜드 비교"
      body = +crumb(['브랜드 비교', '/vs/'], [mlsfc, nil])
      body << %(<div class="hub-header"><h1>#{WooaHub.h(title)}</h1><p>#{WooaHub.h("#{brands.size}개 브랜드 · 비교 #{WooaHub.comma(pair_count)}건")}</p></div>)
      body << %(<p class="hub-lead">#{WooaHub.h("가맹점이 많은 #{mlsfc} 브랜드의 창업비용과 평균매출을 먼저 훑어보고, 아래에서 두 브랜드를 골라 항목별로 비교하세요.")}</p>)
      body << WooaHub::AD
      s = +%(<div class="hub-table-wrap"><table class="hub-table"><thead><tr><th>브랜드</th><th>가맹점</th><th>창업비용 합계</th><th>연 평균매출</th></tr></thead><tbody>)
      brands.each do |e|
        s << %(<tr><td><a href="/brand/#{WooaHub.h(e[:b]['slug'])}/">#{WooaHub.h(e[:name])}</a></td><td>#{WooaHub.comma(e[:stores])}개</td><td>#{WooaHub.h(e[:b]['smtnAmt'])}</td><td>#{WooaHub.h(WooaVs.fmt(e[:sales]))}</td></tr>)
      end
      s << '</tbody></table></div>'
      body << section('주요 브랜드', s)
      seen = {}
      brands.each do |e|
        rest = ctx[:partners][e[:key]].reject { |_, url| seen[url] }
        next if rest.empty?

        rest.each { |_, url| seen[url] = true }
        body << section("#{e[:name]} 비교", WooaHub.chips(rest.map { |o, url| ["vs #{o[:name]}", "#{WooaHub.comma(o[:stores])}개점", url] }))
      end
      body << source_note
      add("vs/#{ctx[:gslug]}", title, "#{mlsfc} 프랜차이즈 #{brands.size}개 브랜드의 창업비용·평균매출·가맹점 수를 두 곳씩 비교합니다.", body)
    end

    def main_index(index)
      total = index.sum { |c| c[:pairs].size }
      body = +crumb(['브랜드 비교', nil])
      body << %(<div class="hub-header"><h1>프랜차이즈 브랜드 비교</h1><p>#{WooaHub.h("#{index.size}개 업종 · 비교 #{WooaHub.comma(total)}건")}</p></div>)
      body << '<p class="hub-lead">창업을 고민할 때는 같은 업종의 두 브랜드를 나란히 놓고 보는 것이 가장 빠릅니다. 업종을 고르세요.</p>'
      body << WooaHub::AD
      index.group_by { |c| c[:lclas] }.each do |lclas, cats|
        chips = cats.sort_by { |c| -c[:pairs].size }.map { |c| [c[:mlsfc], c[:pairs].size, "/vs/#{c[:gslug]}/"] }
        body << section(lclas, WooaHub.chips(chips))
      end
      body << source_note
      add('vs', '프랜차이즈 브랜드 비교 - 창업비용·매출', '같은 업종 프랜차이즈 두 곳의 가맹비·창업비용·평균매출·가맹점 수를 비교합니다.', body)
    end

    def attach(index)
      cats = index.to_h { |c| [[c[:lclas], c[:mlsfc]], "/vs/#{c[:gslug]}/"] }
      @site.pages.each do |page|
        case page.data['layout']
        when 'brand'
          page.data['vsLinks'] = @links[page.data['slug']] if @links.key?(page.data['slug'])
          page.data['vsUrl'] = cats[[page.data['lclas'], page.data['mlsfc']]]
        when 'mlsfc'
          page.data['vsUrl'] = cats[[page.data['lclas'], page.data['mlsfc']]]
        end
      end
    end
  end
end
