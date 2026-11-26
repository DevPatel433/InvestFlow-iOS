// Simulated market-data GraphQL API. Uses the same deterministic price model as MockMarketService.swift.
import { ApolloServer } from '@apollo/server';
import { startStandaloneServer } from '@apollo/server/standalone';
import { readFileSync } from 'node:fs';

const typeDefs = readFileSync(new URL('./schema.graphqls', import.meta.url), 'utf8');
const catalog = [
  ['AAPL','Apple Inc.','Technology',190],['MSFT','Microsoft Corp.','Technology',420],['NVDA','NVIDIA Corp.','Technology',480],
  ['GOOGL','Alphabet Inc.','Technology',150],['AMZN','Amazon.com Inc.','Consumer',180],['TSLA','Tesla Inc.','Consumer',240],
  ['META','Meta Platforms','Technology',500],['JPM','JPMorgan Chase','Financials',195],['V','Visa Inc.','Financials',275],
  ['JNJ','Johnson & Johnson','Healthcare',155],['XOM','Exxon Mobil','Energy',110],['VOO','Vanguard S&P 500 ETF','ETFs',480],
].map(([symbol, name, sector, base]) => ({ symbol, name, sector, base }));

const phase = (s) => [...s].reduce((a, c) => a + (c.codePointAt(0) % 97), 0);
const price = (s, ms) => {
  const base = catalog.find((c) => c.symbol === s)?.base ?? 100, t = ms / 1000, p = phase(s), day = t / 86400;
  const trend = 0.10 * Math.sin(day / 23 + p) + 0.05 * Math.sin(day / 7 + 2 * p);
  const intra = 0.012 * Math.sin(t / 5400 + 3 * p) + 0.004 * Math.sin(t / 600 + p) + 0.0015 * Math.sin(t / 17 + 5 * p);
  return Math.round(Math.max(1, base * (1 + trend + intra)) * 100) / 100;
};
const ranges = { DAY: [900, 96], WEEK: [7200, 84], MONTH: [21600, 120], THREE_MONTHS: [86400, 90], YEAR: [86400, 365] };
const info = ({ symbol, name, sector }) => ({ symbol, name, sector });

const resolvers = { Query: {
  searchStocks: (_, { query }) => catalog.filter((c) => (c.symbol + c.name).toLowerCase().includes(query.toLowerCase())).map(info),
  trending: () => catalog.slice(0, 8).map(info),
  quotes: (_, { symbols }) => {
    const now = Date.now(), midnight = new Date().setHours(0, 0, 0, 0);
    return symbols.filter((s) => catalog.some((c) => c.symbol === s))
      .map((s) => ({ symbol: s, price: price(s, now), previousClose: price(s, midnight), timestamp: new Date(now).toISOString() }));
  },
  history: (_, { symbol, range }) => {
    const [step, n] = ranges[range], now = Date.now();
    return Array.from({ length: n }, (_, i) => { const ms = now - (n - 1 - i) * step * 1000;
      return { timestamp: new Date(ms).toISOString(), price: price(symbol, ms) }; });
  },
} };

const { url } = await startStandaloneServer(new ApolloServer({ typeDefs, resolvers }), { listen: { port: 4000 } });
console.log(`InvestFlow GraphQL ready at ${url}`);
