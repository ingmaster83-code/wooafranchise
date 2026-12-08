# frozen_string_literal: true
# 우아프랜차이즈: 본사별 · 업종 순위 · 창업비용대별 목록 페이지
require_relative 'hub_common'
require_relative 'brand_generator'

module WooaLists
  BANDS = [
    ['under-3000', '3천만원 이하', 0, 3_000],
    ['3000-5000', '3천만~5천만원', 3_000, 5_000],
    ['5000-10000', '5천만~1억원', 5_000, 10_000],
    ['10000-20000', '1억~2억원', 10_000, 20_000],
    ['over-20000', '2억원 이상', 20_000, Float::INFINITY]
  ].freeze

  SOURCE = '공정거래위원회 가맹사업 정보공개서 기준입니다. 금액과 가맹점 수는 공시 시점 값이므로 계약 전에 최신 정보공개서를 반드시 확인하세요.'

  def self.num(value)
    s = value.to_s.delete(',')
    s =~ /\A\d+\z/ ? s.to_i : nil
  end

  def self.money(value)
    m = Jekyll::FrcStats.mid(value.to_s.delete(','))
    m && m.positive? ? m : nil
  end

  def self.fmt(v)
    v ? Jekyll::FrcStats.fmt(v) : '-'
  end

  # 순위 지표: key => [표시명, 값 람다(작을수록 앞이면 음수 없이), 정렬 방향, 칸 제목, 값 표시]
  METRICS = {
    'stores' => ['가맹점 많은', ->(b) { v = num(b['frcsCnt']); v&.positive? ? v : nil }, :desc, '가맹점 수', ->(v) { "#{WooaHub.comma(v)}개" }],
    'sales' => ['평균매출 높은', ->(b) { money(b['avrgSls']) }, :desc, '연 평균매출', ->(v) { fmt(v) }],
    'area-sales' => ['면적당 매출 높은', ->(b) { money(b['arUnitAvrgSls']) }, :desc, '면적(3.3㎡)당 연매출', ->(v) { fmt(v) }],
    'low-cost' => ['창업비용 적은', ->(b) { money(b['smtnAmt']) }, :asc, '총 창업비용', ->(v) { fmt(v) }],
    'low-fee' => ['가맹비 적은', ->(b) { money(b['jngAmt']) }, :asc, '가맹비', ->(v) { fmt(v) }],
    'new' => ['신규 가맹점 많은', ->(b) { v = num(b['newFrcsCnt']); v&.positive? ? v : nil }, :desc, '신규 개점', ->(v) { "#{WooaHub.comma(v)}개" }],
    'stable' => ['계약 해지 비율 낮은',
                 lambda { |b|
                   open = num(b['frcsCnt'])
                   ended = num(b['ctrtEndCnt'])
                   open && ended && open >= 10 ? (ended * 100.0 / (open + ended)).round(1) : nil
                 }, :asc, '계약 해지 비율', ->(v) { "#{v}%" }]
  }.freeze

  class Generator < Jekyll::Generator
    safe true
    priority :low

    def generate(site)
      @site = site
      @made = 0
      all = (site.data['brand_all'] || []).reject { |b| b['slug'].to_s.empty? || b['brandNm'].to_s.empty? }
      return if all.empty?

      @groups = all.group_by { |b| [b['lclas'].to_s, b['mlsfc'].to_s] }.reject { |(_, m), _| m.empty? }
      company = company_pages(all)
      ranks = rank_pages
      costs = cost_pages(all)
      site.pages.each do |page|
        case page.data['layout']
        when 'brand'
          page.data['companyUrl'] = company[page.data['corpNm'].to_s.strip]
          page.data['rankLinks'] = ranks[[page.data['lclas'], page.data['mlsfc']]]
        when 'mlsfc'
          key = [page.data['lclas'], page.data['mlsfc']]
          page.data['rankLinks'] = Array(ranks[key]) + Array(costs[key])
        end
      end
      Jekyll.logger.info 'ListGenerator:', "본사·순위·비용대 페이지 #{@made}개"
    end

    private

    def add(dir, title, desc, body)
      body << %(<p class="hub-note">#{WooaHub.h(SOURCE)}</p>)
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

    def head(title, sub, lead)
      %(<div class="hub-header"><h1>#{WooaHub.h(title)}</h1><p>#{WooaHub.h(sub)}</p></div><p class="hub-lead">#{WooaHub.h(lead)}</p>)
    end

    def section(title, inner)
      %(<div class="hub-section"><h2>#{WooaHub.h(title)}</h2>#{inner}</div>)
    end

    # rows: [[brand, [칸 값...]], ...]
    def table(cols, rows)
      s = +%(<div class="hub-table-wrap"><table class="hub-table"><thead><tr><th>브랜드</th>#{cols.map { |c| "<th>#{WooaHub.h(c)}</th>" }.join}</tr></thead><tbody>)
      rows.each do |b, vals|
        s << %(<tr><td><a href="/brand/#{WooaHub.h(b['slug'])}/">#{WooaHub.h(b['brandNm'])}</a></td>#{vals.map { |v| "<td>#{WooaHub.h(v)}</td>" }.join}</tr>)
      end
      s << '</tbody></table></div>'
    end

    def basic_rows(list)
      list.map do |b|
        stores = WooaLists.num(b['frcsCnt'])
        [b, [b['mlsfc'].to_s, stores ? "#{WooaHub.comma(stores)}개" : '-', WooaLists.fmt(WooaLists.money(b['avrgSls'])),
             WooaLists.fmt(WooaLists.money(b['smtnAmt']))]]
      end
    end

    BASIC = ['업종', '가맹점', '연 평균매출', '총 창업비용'].freeze

    # ── 본사별 ──
    def company_pages(all)
      by_corp = all.group_by { |b| b['corpNm'].to_s.strip }.select { |k, l| !k.empty? && l.size >= 2 }
      used = Hash.new(0)
      urls = {}
      by_corp.keys.sort.each do |corp|
        base = WooaHub.slugify(corp)
        next if base.empty?

        used[base] += 1
        slug = used[base] > 1 ? "#{base}-#{used[base]}" : base
        urls[corp] = "/company/#{slug}/"
      end

      by_corp.each do |corp, list|
        url = urls[corp]
        next unless url

        list = list.sort_by { |b| -(WooaLists.num(b['frcsCnt']) || 0) }
        stores = list.sum { |b| WooaLists.num(b['frcsCnt']) || 0 }
        names = list.map { |b| b['brandNm'] }
        info = list.find { |b| !b['hqAddr'].to_s.empty? } || list.first
        facts = []
        facts << "대표: #{info['rprsvNm']}" unless info['rprsvNm'].to_s.empty?
        facts << "본사 주소: #{info['hqAddr']}" unless info['hqAddr'].to_s.empty?
        facts << "기업 규모: #{info['entScale']}" unless info['entScale'].to_s.empty? || info['entScale'] == '대상아님'
        lead = "#{corp}의 가맹 브랜드는 #{list.size}개이며 공시된 가맹점은 모두 #{WooaHub.comma(stores)}개입니다. #{names.first(4).join(', ')} 등을 운영합니다."

        body = +crumb(['본사별', '/company/'], [corp, nil])
        body << head("#{corp} 프랜차이즈 브랜드", "브랜드 #{list.size}개 · 가맹점 #{WooaHub.comma(stores)}개", lead)
        body << WooaHub::AD
        body << %(<ul class="hub-facts">#{facts.map { |f| "<li>#{WooaHub.h(f)}</li>" }.join}</ul>) unless facts.empty?
        body << section('브랜드별 비교', table(BASIC, basic_rows(list)))
        body << WooaHub.faq([
          ["#{corp}의 브랜드는 무엇이 있나요?", "#{names.first(10).join(', ')}#{names.size > 10 ? ' 등' : ''} #{list.size}개입니다."],
          ['한 본사의 다른 브랜드 조건도 같나요?', '가맹비·교육비·보증금 등은 브랜드마다 따로 공시됩니다. 브랜드별 정보공개서를 확인하세요.']
        ])
        add(url[1..-2], "#{corp} 프랜차이즈 브랜드 #{list.size}개 - 창업비용·매출", "#{lead} 브랜드별 창업비용과 평균매출 비교.", body)
      end

      rows = urls.filter_map do |corp, url|
        list = by_corp[corp]
        [corp, list.size, url]
      end
      body = +crumb(['본사별', nil])
      body << head('프랜차이즈 본사별 브랜드', "본사 #{WooaHub.comma(rows.size)}곳", '브랜드를 2개 이상 운영하는 가맹본부 목록입니다. 숫자는 브랜드 수입니다.')
      body << WooaHub::AD
      body << WooaHub.chips(rows.sort_by { |c, n, _| [-n, c] })
      add('company', '프랜차이즈 본사별 브랜드 목록', '브랜드를 여러 개 운영하는 프랜차이즈 가맹본부와 브랜드 목록.', body)
      urls
    end

    # ── 업종별 순위 ──
    def rank_pages
      links = {}
      @groups.each do |(lclas, mlsfc), list|
        gslug = WooaHub.slugify("#{lclas}-#{mlsfc}")
        made = METRICS.filter_map do |key, (label, value, dir, col, show)|
          scored = list.filter_map { |b| v = value.call(b); [b, v] if v }
          next if scored.size < 5

          scored.sort_by! { |b, v| [dir == :desc ? -v : v, -(WooaLists.num(b['frcsCnt']) || 0), b['brandNm'].to_s] }
          [key, label, col, show, scored]
        end
        next if made.empty?

        tabs = made.map { |key, label, _, _, scored| [label, scored.size, "/rank/#{gslug}/#{key}/"] }
        made.each do |key, label, col, show, scored|
          top = scored.first(30)
          title = "#{label} #{mlsfc} 프랜차이즈 순위"
          vals = scored.map(&:last).sort
          mid = vals[vals.size / 2]
          lead = "#{mlsfc} 업종에서 #{col} 정보를 공개한 브랜드 #{WooaHub.comma(scored.size)}곳 중 상위 #{top.size}곳입니다. " \
                 "1위는 #{top[0][0]['brandNm']}(#{show.call(top[0][1])})이고, 업종 중간값은 #{show.call(mid)}입니다."
          rows = top.each_with_index.map do |(b, v), i|
            stores = WooaLists.num(b['frcsCnt'])
            extra = key == 'stores' ? WooaLists.fmt(WooaLists.money(b['smtnAmt'])) : (stores ? "#{WooaHub.comma(stores)}개" : '-')
            [b, ["#{i + 1}위", show.call(v), extra]]
          end
          body = +crumb(['업종별 순위', '/rank/'], [mlsfc, "/industry/#{lclas}/#{mlsfc}/"], [label, nil])
          body << head(title, "#{lclas} · #{WooaHub.comma(scored.size)}개 브랜드 비교", lead)
          body << WooaHub::AD
          body << table(['순위', col, key == 'stores' ? '총 창업비용' : '가맹점'], rows)
          body << section("#{mlsfc} 다른 기준 순위", WooaHub.chips(tabs.reject { |_, _, u| u.end_with?("/#{key}/") }))
          others = @groups.keys.select { |l, m| l == lclas && m != mlsfc }.filter_map do |l, m|
            s = @groups[[l, m]]
            n = s.count { |b| value_ok?(key, b) }
            [m, n, "/rank/#{WooaHub.slugify("#{l}-#{m}")}/#{key}/"] if n >= 5
          end
          body << section("다른 업종의 #{label} 순위", WooaHub.chips(others.sort_by { |_, n, _| -n })) unless others.empty?
          body << WooaHub.faq([
            ["#{mlsfc} 중 #{label} 브랜드는?", "#{top.first(3).map { |b, v| "#{b['brandNm']}(#{show.call(v)})" }.join(', ')} 순입니다."],
            ['순위만 보고 결정해도 되나요?', '상권, 임대료, 인건비에 따라 실제 수익은 크게 다릅니다. 매출은 이익이 아니며, 가맹점주에게 직접 현황을 확인하는 것이 좋습니다.']
          ])
          add("rank/#{gslug}/#{key}", "#{title} TOP #{top.size}", lead, body)
        end
        links[[lclas, mlsfc]] = tabs.map { |label, n, url| { 'name' => "#{label} 순위", 'count' => n, 'url' => url } }
      end

      body = +crumb(['업종별 순위', nil])
      body << head('프랜차이즈 업종별 순위', "#{links.size}개 업종", '가맹점 수, 평균매출, 창업비용 등 기준별로 업종 안에서 브랜드를 비교합니다.')
      body << WooaHub::AD
      links.each do |(_, mlsfc), ls|
        body << section(mlsfc, WooaHub.chips(ls.map { |l| [l['name'], l['count'], l['url']] }))
      end
      add('rank', '프랜차이즈 업종별 순위', '업종별 가맹점 수·평균매출·창업비용 순위.', body)
      links
    end

    def value_ok?(key, brand)
      !METRICS[key][1].call(brand).nil?
    end

    # ── 창업비용대별 ──
    def cost_pages(all)
      with_cost = all.filter_map { |b| v = WooaLists.money(b['smtnAmt']); [b, v] if v }
      by_band = BANDS.to_h do |slug, label, lo, hi|
        [slug, [label, with_cost.select { |_, v| v > lo && v <= hi }.map(&:first)]]
      end
      links = {}
      band_tabs = by_band.map { |slug, (label, list)| [label, list.size, "/cost/#{slug}/"] }
      by_band.each do |slug, (label, list)|
        next if list.empty?

        groups = list.group_by { |b| [b['lclas'].to_s, b['mlsfc'].to_s] }.select { |(_, m), l| !m.empty? && l.size >= 3 }
        chips = groups.map { |(l, m), sub| [m, sub.size, "/cost/#{slug}/#{WooaHub.slugify("#{l}-#{m}")}/"] }.sort_by { |_, n, _| -n }
        sorted = list.sort_by { |b| [-(WooaLists.num(b['frcsCnt']) || 0), b['brandNm'].to_s] }
        lead = "총 창업비용 #{label}으로 공시된 프랜차이즈는 #{WooaHub.comma(list.size)}개입니다. 가맹점이 많은 곳은 #{sorted.first(3).map { |b| b['brandNm'] }.join(', ')}입니다."
        body = +crumb(['창업비용별', '/cost/'], [label, nil])
        body << head("창업비용 #{label} 프랜차이즈", "#{WooaHub.comma(list.size)}개 브랜드", lead)
        body << WooaHub::AD
        body << section('업종별', WooaHub.chips(chips))
        body << section('가맹점 많은 순 60곳', table(BASIC, basic_rows(sorted.first(60))))
        body << section('다른 금액대', WooaHub.chips(band_tabs.reject { |l, _, _| l == label }))
        add("cost/#{slug}", "창업비용 #{label} 프랜차이즈 #{WooaHub.comma(list.size)}개", lead, body)

        groups.each do |(lclas, mlsfc), sub|
          gslug = WooaHub.slugify("#{lclas}-#{mlsfc}")
          sub = sub.sort_by { |b| [-(WooaLists.num(b['frcsCnt']) || 0), b['brandNm'].to_s] }
          lead2 = "#{mlsfc} 업종에서 총 창업비용 #{label}으로 공시된 브랜드는 #{WooaHub.comma(sub.size)}개입니다. #{sub.first(3).map { |b| b['brandNm'] }.join(', ')} 등이 있습니다."
          b2 = +crumb(['창업비용별', '/cost/'], [label, "/cost/#{slug}/"], [mlsfc, nil])
          b2 << head("#{label} #{mlsfc} 창업", "#{lclas} · #{WooaHub.comma(sub.size)}개 브랜드", lead2)
          b2 << WooaHub::AD
          b2 << table(BASIC, basic_rows(sub.first(80)))
          same = BANDS.filter_map do |s, l, _, _|
            n = by_band[s][1].count { |b| b['lclas'] == lclas && b['mlsfc'] == mlsfc }
            [l, n, "/cost/#{s}/#{gslug}/"] if s != slug && n >= 3
          end
          b2 << section("#{mlsfc} 다른 금액대", WooaHub.chips(same)) unless same.empty?
          b2 << WooaHub.faq([
            ["#{label}으로 열 수 있는 #{mlsfc} 브랜드는?", "#{sub.first(5).map { |b| b['brandNm'] }.join(', ')} 등 #{sub.size}개입니다."],
            ['공시 창업비용에 임대료도 들어가나요?', '보통 점포 임차 보증금과 권리금은 포함되지 않습니다. 인테리어 면적 기준도 정보공개서에서 확인하세요.']
          ])
          add("cost/#{slug}/#{gslug}", "#{label} #{mlsfc} 프랜차이즈 창업 #{sub.size}곳", lead2, b2)
          (links[[lclas, mlsfc]] ||= []) << { 'name' => "창업비용 #{label}", 'count' => sub.size, 'url' => "/cost/#{slug}/#{gslug}/" }
        end
      end
      body = +crumb(['창업비용별', nil])
      body << head('창업비용별 프랜차이즈 찾기', "#{WooaHub.comma(with_cost.size)}개 브랜드", '예산에 맞는 금액대를 고르면 업종별 브랜드를 볼 수 있습니다.')
      body << WooaHub::AD
      body << WooaHub.chips(band_tabs)
      add('cost', '창업비용별 프랜차이즈 찾기', '3천만원 이하부터 2억원 이상까지 예산별 프랜차이즈 목록.', body)
      links
    end
  end
end
