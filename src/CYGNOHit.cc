#include "CYGNOHit.hh"
#include "G4UnitsTable.hh"
#include "G4VVisManager.hh"
#include "G4Circle.hh"
#include "G4Colour.hh"
#include "G4VisAttributes.hh"
#include "CYGNOSRIMQuenching.hh"
#include "G4Exception.hh"
#include <algorithm>
#include <set>
#include <string>
#include <utility>

G4ThreadLocal G4Allocator<CYGNOHit>* CYGNOHitAllocator=0;

CYGNOHit::CYGNOHit() {}

CYGNOHit::~CYGNOHit() {}

CYGNOHit::CYGNOHit(const CYGNOHit& right)
  : G4VHit()
{
  parentID   = right.parentID;
  particleID   = right.particleID;
  trackID   = right.trackID;
  globalTime = right.globalTime;
  kinEne = right.kinEne;
  processIni = right.processIni;
  processFin = right.processFin;
  edep      = right.edep;
  pos       = right.pos;
  trackLen       = right.trackLen;
}

const CYGNOHit& CYGNOHit::operator=(const CYGNOHit& right)
{
  parentID   = right.parentID;
  particleID  = right.particleID;
  trackID   = right.trackID;
  globalTime = right.globalTime;
  kinEne = right.kinEne;
  processIni = right.processIni;
  processFin = right.processFin;
  edep      = right.edep;
  pos       = right.pos;
  trackLen       = right.trackLen;

  return *this;
}

G4int CYGNOHit::operator==(const CYGNOHit& right) const
{
  return (this==&right) ? 1 : 0;
}

void CYGNOHit::Draw()
{
  G4VVisManager* pVVisManager = G4VVisManager::GetConcreteInstance();
  if(pVVisManager)
  {
    G4Circle circle(pos);
    circle.SetScreenSize(2.);
    circle.SetFillStyle(G4Circle::filled);
    G4Colour colour(1.,0.,0.);
    G4VisAttributes attribs(colour);
    circle.SetVisAttributes(attribs);
    pVVisManager->Draw(circle);
  }
}

void CYGNOHit::Print()
{
//  G4cout << "  parent id : " << parentID
//	 << "  particleID : " << particleID
//	 << "  track id : " << trackID
// 	 << "  global time : " << G4BestUnit(globalTime,"Time")
//	 << "  kinetic energy : " << G4BestUnit(kinEne,"Energy")
//	 << "  process ini : " << processIni 
//	 << "  process fin : " << processFin 
//     << "  detector number : " << detN
//	 << "  energy deposit : " << G4BestUnit(edep,"Energy")
//	 << "  position : " << G4BestUnit(pos,"Length") << G4endl;
}


namespace {
// One warning per PDG and thread; the run continues.
void WarnOnce(const char* code, int pdg, const G4String& text)
{
  static G4ThreadLocal std::set<std::pair<std::string,int>>* seen = nullptr;
  if (!seen) seen = new std::set<std::pair<std::string,int>>;
  if (!seen->insert({code, pdg}).second) return;
  G4ExceptionDescription message;
  message << text << " (PDG " << pdg << "; reported once per thread)";
  G4Exception("CYGNOHit::ApplyQuenching", code, JustWarning, message);
}

CYGNOSRIM::Response HitResponse(const CYGNOSRIM::Model& model, double energy_keV)
{
  if (!std::isfinite(energy_keV) || energy_keV < 0.) {
    G4ExceptionDescription message;
    message << "SRIM QF for PDG " << model.pdg << " received " << energy_keV << " keV.";
    G4Exception("CYGNOHit::HitResponse", "SRIMQF001", FatalException, message);
    // Also fail if a custom Geant4 exception handler returns.
    throw std::out_of_range("Invalid kinetic energy for CYGNO SRIM QF");
  }
  if (energy_keV > model.hi) {
    // Explicit continuation, not TRIM data: R(E)=E*QF stays continuous and
    // grows with the boundary slope dR/dE, capped at 1 (no QF above unity).
    // At 3 MeV the imported light-ion models already have QF>0.96.
    WarnOnce("SRIMQF003", model.pdg,
             "Kinetic energy above the fitted SRIM/TRIM domain; using a linear R(E) continuation");
    const auto top = CYGNOSRIM::Evaluate(model, model.hi);
    const double slope = std::min(top.dRdE, 1.);
    const double response = model.hi*top.qf + (energy_keV - model.hi)*slope;
    return {response/energy_keV, slope};
  }
  if (energy_keV >= model.lo) return CYGNOSRIM::Evaluate(model, energy_keV);

  // Explicit extrapolation, not SRIM data: match QF and its first derivative
  // at the lower fitted boundary (25 eV) using QF(E)=QF(Eb)*(E/Eb)^beta, with beta=dln(QF)/dln(E).
  // Every model has beta>-1, so R(0)=0. For Ba, Ce, Z>=80, Ni60 and Cu65
  // TRIM's QF falls from 25 eV to ~0.2 keV, so beta<0 and QF rises below 25 eV.
  const auto boundary = CYGNOSRIM::Evaluate(model, model.lo);
  const double beta = boundary.dRdE / boundary.qf - 1.;
  const double qf = boundary.qf * std::pow(energy_keV / model.lo, beta);
  // With beta<0, QF would exceed 1 below ~0.1 eV: cap it so that R(E)<=E.
  if (qf >= 1.) return {1., 1.};
  return {qf, (1. + beta) * qf};
}
} // namespace

void CYGNOHit::ApplyQuenching()
{
  const auto* model = CYGNOSRIM::FindModel(particleID);
    if (model) {
      // Integrate the same TRIM derivative over the finite local deposit.
      // This removes the step-size-dependent left-endpoint quadrature bias.
      const double raw = edep;
      if (raw < 1.e-6*kinEne)
        edep *= HitResponse(*model, kinEne - 0.5*raw).dRdE;
      else {
        // R(0)=0 for every model (beta>-1), also where beta<0 makes QF(0) infinite.
        const auto response = [model](double energy_keV) {
          return energy_keV == 0. ? 0. : energy_keV*HitResponse(*model, energy_keV).qf;
        };
        edep = response(kinEne) - response(std::max(0., kinEne - raw));
      }
    }
    else
      WarnOnce("SRIMQF002", particleID,
               "No SRIM/TRIM response model for this ion; its deposit is left unquenched");
}

void CYGNOHit::ApplyQuenchingAvg()
{
    ApplyQuenching();
}
